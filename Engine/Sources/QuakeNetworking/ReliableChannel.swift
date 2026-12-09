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
public struct ReliableChannel: Sendable {
    /// `ReSendMessage` runs when a fragment has waited this long for its acknowledgement.
    public static let retransmitInterval = 1.0

    /// Packets the channel wants written, oldest first.
    public private(set) var outgoing: [Datagram] = []

    private var sendSequence: UInt32
    private var acknowledgedSequence: UInt32
    private var unreliableSendSequence: UInt32
    private var receiveSequence: UInt32
    private var unreliableReceiveSequence: UInt32
    /// The unsent rest of the reliable message, starting with the fragment in flight.
    private var unacknowledged: [UInt8] = []
    private var canSend = true
    /// An acknowledgement arrived and the next fragment is due (`sendNext`).
    private var sendsNextFragment = false
    private var lastSendTime = 0.0
    /// The fragments of the reliable message being received.
    private var partialMessage: [UInt8] = []

    /// A fresh channel. Every sequence starts at `firstSequence`, which is 0 on the wire; tests start
    /// near the top of the range to cross the wrap.
    public init(firstSequence: UInt32 = 0) {
        sendSequence = firstSequence
        acknowledgedSequence = firstSequence
        unreliableSendSequence = firstSequence
        receiveSequence = firstSequence
        unreliableReceiveSequence = firstSequence
    }

    /// Hands over the packets waiting to be written.
    public mutating func takeOutgoing() -> [Datagram] {
        defer { outgoing.removeAll(keepingCapacity: true) }
        return outgoing
    }

    // MARK: Sending

    /// `Datagram_CanSendMessage`: whether the last reliable message is fully acknowledged. A due
    /// fragment is sent first.
    public mutating func canSendReliable(at time: Double) -> Bool {
        if sendsNextFragment { sendFragment(sequence: nextSequence(), at: time) }
        return canSend
    }

    /// `Datagram_SendMessage`: starts a reliable message. Call only when `canSendReliable` is true.
    public mutating func sendReliable(_ message: [UInt8], at time: Double) throws(ChannelError) {
        guard canSend else { throw .busy }
        guard !message.isEmpty, message.count <= QuakeProtocol.maximumMessage else { throw .badLength }
        unacknowledged = message
        canSend = false
        sendFragment(sequence: nextSequence(), at: time)
    }

    /// `Datagram_SendUnreliableMessage`.
    public mutating func sendUnreliable(_ message: [UInt8]) throws(ChannelError) {
        guard !message.isEmpty, message.count <= Datagram.maximumPayload else { throw .badLength }
        outgoing.append(.unreliable(sequence: unreliableSendSequence, payload: message))
        unreliableSendSequence &+= 1
    }

    /// The start of `Datagram_GetMessage`: a fragment unacknowledged for a second is sent again.
    public mutating func retransmitIfDue(at time: Double) {
        guard !canSend, time - lastSendTime > Self.retransmitInterval else { return }
        sendFragment(sequence: sendSequence &- 1, at: time)
    }

    /// The end of `Datagram_GetMessage`: the fragment an acknowledgement released is sent.
    public mutating func sendDueFragment(at time: Double) {
        if sendsNextFragment { sendFragment(sequence: nextSequence(), at: time) }
    }

    private mutating func nextSequence() -> UInt32 {
        defer { sendSequence &+= 1 }
        return sendSequence
    }

    /// `SendMessageNext` and `ReSendMessage`: the first fragment of what is unacknowledged.
    private mutating func sendFragment(sequence: UInt32, at time: Double) {
        let isEnd = unacknowledged.count <= Datagram.maximumPayload
        let payload = Array(unacknowledged.prefix(Datagram.maximumPayload))
        outgoing.append(.reliable(sequence: sequence, isEndOfMessage: isEnd, payload: payload))
        sendsNextFragment = false
        lastSendTime = time
    }

    // MARK: Receiving

    /// One packet of `Datagram_GetMessage`'s loop. Returns the message it completes, if any.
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

/// A message a channel cannot send.
public enum ChannelError: Error, Sendable, Equatable {
    /// The last reliable message is not yet acknowledged.
    case busy
    /// Empty, or longer than a reliable (8,192 bytes) or unreliable (1,024 bytes) message may be.
    case badLength
    /// The connection has been closed.
    case closed
}
