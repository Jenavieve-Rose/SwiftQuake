// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake net.h (NETFLAG_*, NET_HEADERSIZE) and net_dgrm.c
// (Datagram_SendMessage, Datagram_SendUnreliableMessage, Datagram_GetMessage).
import QuakeFoundation

/// One UDP packet of the NetQuake datagram protocol.
///
/// Every packet starts with a 32-bit word in network byte order: flags in the high 16 bits and the
/// whole packet's length in the low 16. Game packets follow it with a 32-bit sequence number, also in
/// network byte order. Bodies are Quake messages, little-endian like every other protocol 15 field.
///
/// ``encoded`` turns a packet into the bytes to send, and ``init(decoding:)`` reads them back. A
/// ``DatagramConnection`` sends and receives the three game kinds; a ``DatagramListener`` and a
/// ``DatagramConnector`` use ``control(_:)``.
///
/// ```swift
/// let packet = Datagram.unreliable(sequence: 7, payload: [1, 2, 3])
/// let copy = try Datagram(decoding: packet.encoded)
/// // copy == packet
/// ```
public enum Datagram: Sendable, Equatable {
    /// A connection request or reply on the server's listening port (`NETFLAG_CTL`).
    case control(ControlMessage)
    /// One fragment of a reliable message.
    ///
    /// The last fragment carries `isEndOfMessage` (`NETFLAG_EOM`).
    case reliable(sequence: UInt32, isEndOfMessage: Bool, payload: [UInt8])
    /// The receiver has the reliable fragment with this sequence (`NETFLAG_ACK`).
    case acknowledgement(sequence: UInt32)
    /// A message that may be lost, such as a move or an entity update (`NETFLAG_UNRELIABLE`).
    case unreliable(sequence: UInt32, payload: [UInt8])

    /// The size of a game packet's header in bytes: the flags-and-length word and the sequence number
    /// (`NET_HEADERSIZE`).
    public static let headerSize = 8
    /// The most message bytes one game packet carries (`MAX_DATAGRAM`).
    public static let maximumPayload = QuakeProtocol.maximumDatagram

    /// The flag bits in the high half of a packet's first word (`NETFLAG_*`).
    ///
    /// The low 16 bits of the word hold the packet's length, which ``lengthMask`` selects. A control
    /// packet has only ``control`` set; a game packet has one kind flag, and a reliable fragment may
    /// add ``endOfMessage``.
    struct Flags: OptionSet {
        /// The word's bits, flags and length together.
        let rawValue: UInt32

        /// The bits of the first word that hold the packet's length in bytes (`NETFLAG_LENGTH_MASK`).
        static let lengthMask: UInt32 = 0x0000_ffff

        /// The packet is a fragment of a reliable message (`NETFLAG_DATA`).
        static let data = Flags(rawValue: 0x0001_0000)

        /// The packet acknowledges a reliable fragment (`NETFLAG_ACK`).
        static let acknowledgement = Flags(rawValue: 0x0002_0000)

        /// A request to send a reliable fragment again (`NETFLAG_NAK`).
        ///
        /// ``init(decoding:)`` doesn't recognise it.
        static let negativeAcknowledgement = Flags(rawValue: 0x0004_0000)

        /// The fragment is the last of its message (`NETFLAG_EOM`).
        static let endOfMessage = Flags(rawValue: 0x0008_0000)

        /// The packet carries an unreliable message (`NETFLAG_UNRELIABLE`).
        static let unreliable = Flags(rawValue: 0x0010_0000)

        /// The packet is a control message on the listening port (`NETFLAG_CTL`).
        static let control = Flags(rawValue: 0x8000_0000)
    }

    /// The packet as it goes on the wire.
    ///
    /// The first word's length field is the whole packet's size, header included. The result is what
    /// ``init(decoding:)`` accepts.
    public var encoded: [UInt8] {
        switch self {
        case .control(let message):
            let body = message.encoded
            return Self.bigEndianBytes(Flags.control.rawValue | UInt32(body.count + 4)) + body
        case .reliable(let sequence, let isEndOfMessage, let payload):
            let flags: Flags = isEndOfMessage ? [.data, .endOfMessage] : .data
            return Self.gamePacket(flags: flags, sequence: sequence, payload: payload)
        case .acknowledgement(let sequence):
            return Self.gamePacket(flags: .acknowledgement, sequence: sequence, payload: [])
        case .unreliable(let sequence, let payload):
            return Self.gamePacket(flags: .unreliable, sequence: sequence, payload: payload)
        }
    }

    /// Creates a packet by reading received bytes.
    ///
    /// The length in the header must equal the packet's size, as `_Datagram_Connect` and
    /// `_Datagram_CheckNewConnections` insist for control packets. For a game packet the kind flags are
    /// tested in the order unreliable, acknowledgement, data, and any other bits are ignored, as
    /// `Datagram_GetMessage` does.
    ///
    /// ```swift
    /// guard let packet = try? Datagram(decoding: received.bytes) else { return }
    /// ```
    ///
    /// - Parameter bytes: One whole received packet.
    /// - Throws: ``MalformedDatagram/tooShort`` when `bytes` is shorter than its header,
    ///   ``MalformedDatagram/lengthMismatch`` when the header's length isn't `bytes.count`,
    ///   ``MalformedDatagram/unknownKind`` when a game packet has no kind flag, and the errors of
    ///   ``ControlMessage/init(decoding:)`` for a control packet.
    public init(decoding bytes: [UInt8]) throws(MalformedDatagram) {
        guard bytes.count >= 4 else { throw .tooShort }
        let word = Self.bigEndianValue(bytes, at: 0)
        let flags = Flags(rawValue: word & ~Flags.lengthMask)
        guard Int(word & Flags.lengthMask) == bytes.count else { throw .lengthMismatch }
        if flags == .control {
            self = .control(try ControlMessage(decoding: Array(bytes[4...])))
            return
        }
        guard bytes.count >= Self.headerSize else { throw .tooShort }
        let sequence = Self.bigEndianValue(bytes, at: 4)
        let payload = Array(bytes[Self.headerSize...])
        // `Datagram_GetMessage` tests the flags in this order and ignores the rest.
        if flags.contains(.unreliable) {
            self = .unreliable(sequence: sequence, payload: payload)
        } else if flags.contains(.acknowledgement) {
            self = .acknowledgement(sequence: sequence)
        } else if flags.contains(.data) {
            self = .reliable(sequence: sequence, isEndOfMessage: flags.contains(.endOfMessage), payload: payload)
        } else {
            throw .unknownKind
        }
    }

    /// Returns the bytes of a game packet: the flags-and-length word, the sequence number and `payload`.
    ///
    /// - Parameters:
    ///   - flags: The kind flags to set; the length is added to them.
    ///   - sequence: The packet's sequence number.
    ///   - payload: The message bytes, possibly empty.
    /// - Returns: The packet's bytes, ready to send.
    private static func gamePacket(flags: Flags, sequence: UInt32, payload: [UInt8]) -> [UInt8] {
        let length = UInt32(headerSize + payload.count)
        return bigEndianBytes(flags.rawValue | length) + bigEndianBytes(sequence) + payload
    }

    /// Returns the four bytes of `value`, most significant first (`BigLong`).
    ///
    /// - Parameter value: The number to write.
    /// - Returns: Four bytes in network byte order.
    static func bigEndianBytes(_ value: UInt32) -> [UInt8] {
        [
            UInt8(truncatingIfNeeded: value >> 24), UInt8(truncatingIfNeeded: value >> 16),
            UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value),
        ]
    }

    /// Returns the number held by four bytes at `offset`, most significant first (`BigLong`).
    ///
    /// - Parameters:
    ///   - bytes: The bytes to read; at least `offset + 4` of them.
    ///   - offset: The index of the first byte.
    /// - Returns: The number in host byte order.
    static func bigEndianValue(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        bytes[offset..<offset + 4].reduce(0) { $0 << 8 | UInt32($1) }
    }
}

/// The reasons bytes can't be read as a NetQuake datagram.
///
/// ``Datagram/init(decoding:)`` and ``ControlMessage/init(decoding:)`` throw it. The receiver drops
/// the packet, as WinQuake does, and carries on.
///
/// ```swift
/// do {
///     let packet = try Datagram(decoding: bytes)
/// } catch {
///     // Not a datagram: ignore it.
/// }
/// ```
public enum MalformedDatagram: Error, Sendable, Equatable {
    /// The packet is shorter than its header.
    case tooShort

    /// The length in the header isn't the packet's size.
    case lengthMismatch

    /// A control packet's command byte, or a game packet's kind flags, aren't ones the protocol uses.
    case unknownKind

    /// A control packet's fields are cut short or can't be read.
    case malformedControl
}
