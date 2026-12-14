// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake net_dgrm.c (Datagram_SendMessage, SendMessageNext, ReSendMessage,
// Datagram_CanSendMessage, Datagram_SendUnreliableMessage, Datagram_GetMessage) and the sequence
// fields of net.h's qsocket_t.
import QuakeFoundation

/// The sequencing half of a NetQuake connection, without a socket: what to send, and what a
/// received packet means.
///
/// Reliable messages go one at a time. A message longer than one packet is cut into fragments of
/// `Datagram.maximumPayload` bytes; each fragment waits for its acknowledgement before the next is
/// sent, and is sent again after a second without one. The receiver acknowledges every fragment,
/// keeps only the one it expects next, and delivers the message at the fragment marked as its end.
/// Unreliable messages carry their own sequence so stale ones can be dropped.
///
/// Time is passed in, in seconds, so the channel can be run against a simulated link. Packets to
/// send collect in `outgoing`; the owner writes them to its socket.
///
/// ```swift
/// var channel = ReliableChannel()
/// if channel.canSendReliable(at: now) { try channel.sendReliable(message, at: now) }
/// for datagram in channel.takeOutgoing() { socket.send(datagram.encoded, to: peer) }
/// ```
public struct ReliableChannel: Sendable {
    /// `ReSendMessage` runs when a fragment has waited this long for its acknowledgement.
    public static let retransmitInterval = 1.0

    /// Packets the channel wants written, oldest first.
    public private(set) var outgoing: [Datagram] = []

    /// The sequence number the next reliable fragment is sent with.
    private var sendSequence: UInt32

    /// The sequence number the next acknowledgement must carry to count.
    private var acknowledgedSequence: UInt32

    /// The sequence number the next unreliable message is sent with.
    private var unreliableSendSequence: UInt32

    /// The sequence number of the next reliable fragment to accept.
    private var receiveSequence: UInt32

    /// The lowest sequence number an unreliable message may have to be delivered.
    private var unreliableReceiveSequence: UInt32

    /// The unsent rest of the reliable message, starting with the fragment in flight.
    private var unacknowledged: [UInt8] = []
    /// A Boolean value that indicates whether the last reliable message is fully acknowledged (`canSend`).
    private var canSend = true
    /// A Boolean value that indicates whether an acknowledgement has arrived and the next fragment is due
    /// (`sendNext`).
    private var sendsNextFragment = false
    /// The time the last reliable fragment was sent, in seconds.
    private var lastSendTime = 0.0
    /// The fragments of the reliable message being received.
    private var partialMessage: [UInt8] = []

    /// Creates a channel with nothing sent or received.
    ///
    /// Every sequence starts at `firstSequence`, which is 0 on the wire; tests start near the top of the
    /// range to cross the wrap.
    ///
    /// - Parameter firstSequence: The starting value of every sequence number.
    public init(firstSequence: UInt32 = 0) {
        sendSequence = firstSequence
        acknowledgedSequence = firstSequence
        unreliableSendSequence = firstSequence
        receiveSequence = firstSequence
        unreliableReceiveSequence = firstSequence
    }

    /// Hands over the packets waiting to be written.
    ///
    /// - Returns: The packets in ``outgoing``, oldest first. ``outgoing`` is empty afterwards.
    public mutating func takeOutgoing() -> [Datagram] {
        defer { outgoing.removeAll(keepingCapacity: true) }
        return outgoing
    }

    // MARK: Sending

    /// Returns `true` if the last reliable message is fully acknowledged; otherwise, `false`.
    ///
    /// This is `Datagram_CanSendMessage`. A fragment that an acknowledgement has released is sent first.
    ///
    /// - Parameter time: The current time, in seconds.
    /// - Returns: `true` if a new reliable message may be started; otherwise, `false`.
    public mutating func canSendReliable(at time: Double) -> Bool {
        if sendsNextFragment { sendFragment(sequence: nextSequence(), at: time) }
        return canSend
    }

    /// Starts a reliable message (`Datagram_SendMessage`).
    ///
    /// Call only when ``canSendReliable(at:)`` is `true`. The first fragment goes to ``outgoing`` now; the
    /// rest follow as each is acknowledged.
    ///
    /// - Parameters:
    ///   - message: The message's contents. It can't be empty.
    ///   - time: The current time, in seconds.
    /// - Throws: ``ChannelError/busy`` when the last message isn't acknowledged, or
    ///   ``ChannelError/badLength`` when `message` is empty or longer than `QuakeProtocol.maximumMessage`.
    public mutating func sendReliable(_ message: [UInt8], at time: Double) throws(ChannelError) {
        guard canSend else { throw .busy }
        guard !message.isEmpty, message.count <= QuakeProtocol.maximumMessage else { throw .badLength }
        unacknowledged = message
        canSend = false
        sendFragment(sequence: nextSequence(), at: time)
    }

    /// Queues an unreliable message as one packet (`Datagram_SendUnreliableMessage`).
    ///
    /// - Parameter message: The message's contents, from 1 byte to `Datagram.maximumPayload`.
    /// - Throws: ``ChannelError/badLength`` when `message` is empty or longer than `Datagram.maximumPayload`.
    public mutating func sendUnreliable(_ message: [UInt8]) throws(ChannelError) {
        guard !message.isEmpty, message.count <= Datagram.maximumPayload else { throw .badLength }
        outgoing.append(.unreliable(sequence: unreliableSendSequence, payload: message))
        unreliableSendSequence &+= 1
    }

    /// Sends a fragment again when it has gone unacknowledged for more than a second, as the start of
    /// `Datagram_GetMessage` does.
    ///
    /// - Parameter time: The current time, in seconds.
    public mutating func retransmitIfDue(at time: Double) {
        guard !canSend, time - lastSendTime > Self.retransmitInterval else { return }
        sendFragment(sequence: sendSequence &- 1, at: time)
    }

    /// Sends the fragment an acknowledgement released, if there is one, as the end of `Datagram_GetMessage`
    /// does.
    ///
    /// - Parameter time: The current time, in seconds.
    public mutating func sendDueFragment(at time: Double) {
        if sendsNextFragment { sendFragment(sequence: nextSequence(), at: time) }
    }

    /// Returns the next reliable sequence number and advances it, wrapping past `UInt32.max`.
    ///
    /// - Returns: The sequence number to send the next fragment with.
    private mutating func nextSequence() -> UInt32 {
        defer { sendSequence &+= 1 }
        return sendSequence
    }

    /// Sends the first fragment of what is unacknowledged, as `SendMessageNext` and `ReSendMessage` do.
    ///
    /// - Parameters:
    ///   - sequence: The sequence number to send the fragment with.
    ///   - time: The current time, in seconds, recorded for the retransmit timer.
    private mutating func sendFragment(sequence: UInt32, at time: Double) {
        let isEnd = unacknowledged.count <= Datagram.maximumPayload
        let payload = Array(unacknowledged.prefix(Datagram.maximumPayload))
        outgoing.append(.reliable(sequence: sequence, isEndOfMessage: isEnd, payload: payload))
        sendsNextFragment = false
        lastSendTime = time
    }

    // MARK: Receiving

    /// Handles one packet from the peer and returns the message it completes, if any.
    ///
    /// This is one pass of `Datagram_GetMessage`'s loop.
    ///
    /// A reliable fragment is acknowledged whether or not it is the one expected. An acknowledgement
    /// for the fragment in flight releases the next fragment, which ``sendDueFragment(at:)`` or
    /// ``canSendReliable(at:)`` sends.
    ///
    /// - Parameter datagram: A packet that arrived from the peer.
    /// - Returns: The message the packet completes, or `nil` if it completes none.
    public mutating func receive(_ datagram: Datagram) -> ChannelMessage? {
        switch datagram {
        case .control: return nil
        case .unreliable(let sequence, let payload):
            // Serial-number order, so a sequence that wrapped past zero is still newer.
            guard Int32(bitPattern: sequence &- unreliableReceiveSequence) >= 0 else { return nil }
            unreliableReceiveSequence = sequence &+ 1
            return ChannelMessage(isReliable: false, bytes: payload)
        case .acknowledgement(let sequence):
            acknowledge(sequence)
            return nil
        case .reliable(let sequence, let isEndOfMessage, let payload):
            outgoing.append(.acknowledgement(sequence: sequence))
            guard sequence == receiveSequence else { return nil }  // A duplicate, acknowledged again.
            receiveSequence &+= 1
            partialMessage += payload
            guard isEndOfMessage else { return nil }
            defer { partialMessage.removeAll(keepingCapacity: true) }
            return ChannelMessage(isReliable: true, bytes: partialMessage)
        }
    }

    /// Counts an acknowledgement for the fragment in flight and releases the next one.
    ///
    /// - Parameter sequence: The sequence number the peer acknowledged.
    private mutating func acknowledge(_ sequence: UInt32) {
        // Only the fragment in flight counts; stale and duplicate acknowledgements are ignored.
        guard sequence == sendSequence &- 1, sequence == acknowledgedSequence else { return }
        acknowledgedSequence &+= 1
        unacknowledged.removeFirst(min(Datagram.maximumPayload, unacknowledged.count))
        if unacknowledged.isEmpty {
            canSend = true
        } else {
            sendsNextFragment = true
        }
    }
}

/// The reasons a channel can't send a message.
///
/// ``ReliableChannel`` throws ``busy`` and ``badLength``; ``ServerNetwork`` also throws ``closed``.
///
/// ```swift
/// do {
///     try channel.sendReliable(message, at: now)
/// } catch .busy {
///     // Wait until canSendReliable(at:) is true.
/// }
/// ```
public enum ChannelError: Error, Sendable, Equatable {
    /// The last reliable message is not yet acknowledged.
    case busy
    /// Empty, or longer than a reliable (8,192 bytes) or unreliable (1,024 bytes) message may be.
    case badLength
    /// The connection has been closed.
    case closed
}
