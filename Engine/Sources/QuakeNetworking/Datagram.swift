// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake net.h (NETFLAG_*, NET_HEADERSIZE) and net_dgrm.c
// (Datagram_SendMessage, Datagram_SendUnreliableMessage, Datagram_GetMessage).
import QuakeFoundation

/// One UDP packet of the NetQuake datagram protocol.
///
/// Every packet starts with a 32-bit word in network byte order: flags in the high 16 bits and the
/// whole packet's length in the low 16. Game packets follow it with a 32-bit sequence number, also in
/// network byte order. Bodies are Quake messages, little-endian like every other protocol 15 field.
public enum Datagram: Sendable, Equatable {
    /// A connection request or reply on the server's listening port (`NETFLAG_CTL`).
    case control(ControlMessage)
    /// One fragment of a reliable message. The last fragment carries `isEndOfMessage` (`NETFLAG_EOM`).
    case reliable(sequence: UInt32, isEndOfMessage: Bool, payload: [UInt8])
    /// The receiver has the reliable fragment with this sequence (`NETFLAG_ACK`).
    case acknowledgement(sequence: UInt32)
    /// A message that may be lost, such as a move or an entity update (`NETFLAG_UNRELIABLE`).
    case unreliable(sequence: UInt32, payload: [UInt8])

    /// `NET_HEADERSIZE`: the flags-and-length word and the sequence number.
    public static let headerSize = 8
    /// `MAX_DATAGRAM`: the most message bytes one game packet carries.
    public static let maximumPayload = QuakeProtocol.maximumDatagram
    /// `NET_DATAGRAMSIZE`: the largest game packet.
    public static let maximumSize = maximumPayload + headerSize

    /// The bits of the first word (`NETFLAG_*`).
    struct Flags: OptionSet {
        let rawValue: UInt32

        static let lengthMask: UInt32 = 0x0000_ffff
        static let data = Flags(rawValue: 0x0001_0000)
        static let acknowledgement = Flags(rawValue: 0x0002_0000)
        static let negativeAcknowledgement = Flags(rawValue: 0x0004_0000)
        static let endOfMessage = Flags(rawValue: 0x0008_0000)
        static let unreliable = Flags(rawValue: 0x0010_0000)
        static let control = Flags(rawValue: 0x8000_0000)
    }

    /// The packet as it goes on the wire.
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

    /// Reads a packet. The length in the header must equal the packet's size, as `_Datagram_Connect`
    /// and `_Datagram_CheckNewConnections` insist for control packets.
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

    private static func gamePacket(flags: Flags, sequence: UInt32, payload: [UInt8]) -> [UInt8] {
        let length = UInt32(headerSize + payload.count)
        return bigEndianBytes(flags.rawValue | length) + bigEndianBytes(sequence) + payload
    }

    /// `BigLong`: the four bytes of `value`, most significant first.
    static func bigEndianBytes(_ value: UInt32) -> [UInt8] {
        [
            UInt8(truncatingIfNeeded: value >> 24), UInt8(truncatingIfNeeded: value >> 16),
            UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value),
        ]
    }

    /// `BigLong` read back: four bytes at `offset`, most significant first.
    static func bigEndianValue(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        bytes[offset..<offset + 4].reduce(0) { $0 << 8 | UInt32($1) }
    }
}

/// A packet that is not a NetQuake datagram. The receiver drops it, as WinQuake does.
public enum MalformedDatagram: Error, Sendable, Equatable {
    case tooShort
    case lengthMismatch
    case unknownKind
    case malformedControl
}
