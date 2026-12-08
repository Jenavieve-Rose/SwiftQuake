// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake net_loop.c (Loop_Connect, Loop_CheckNewConnections, Loop_GetMessage,
// Loop_SendMessage, Loop_SendUnreliableMessage, Loop_CanSendMessage) and net_main.c.
import QuakeFoundation

/// A message as a connection delivers it: reliable messages arrive in order and are never lost;
/// unreliable ones may be dropped when the receiver falls behind.
public struct ChannelMessage: Sendable, Equatable {
    public var isReliable: Bool
    public var bytes: [UInt8]

    public init(isReliable: Bool, bytes: [UInt8]) {
        self.isReliable = isReliable
        self.bytes = bytes
    }
}

/// The two ends of a connection inside one process, as WinQuake's loopback driver joins a local
/// client to its own server.
///
/// Each end has a receive queue holding at most `QuakeProtocol.maximumMessage` bytes. After an
/// end sends a reliable message it may not send another until the far end has read it.
public struct LoopbackChannel: Sendable {
    public enum End: Sendable, CaseIterable {
        case client, server

        public var far: End { self == .client ? .server : .client }
    }

    /// Bytes of queue each message takes besides its body: type, length and alignment.
    static let messageOverhead = 4

    private var queues: [End: [ChannelMessage]] = [.client: [], .server: []]
    private var queuedBytes: [End: Int] = [.client: 0, .server: 0]
    private var canSend: [End: Bool] = [.client: true, .server: true]
    /// `localconnectpending`: the client has connected and the server has not yet accepted it.
    public private(set) var isConnectionPending = false

    public init() {}

    /// `Loop_Connect`: a fresh pair of sockets, waiting for the server to accept the client.
    public static func connect() -> LoopbackChannel {
        var channel = LoopbackChannel()
        channel.isConnectionPending = true
        return channel
    }

    /// `Loop_CheckNewConnections`: accepts the pending client once. Returns whether there was one.
    public mutating func acceptConnection() -> Bool {
        defer { isConnectionPending = false }
        return isConnectionPending
    }

    /// `Loop_CanSendMessage`.
    public func canSendReliable(from end: End) -> Bool { canSend[end] ?? false }

    /// `Loop_SendMessage`: queues a reliable message for the far end. Throws when the far end's
    /// queue would overflow, which WinQuake treats as a fatal error.
    public mutating func sendReliable(_ bytes: [UInt8], from end: End) throws(ChannelOverflow) {
        guard (queuedBytes[end.far] ?? 0) + bytes.count + Self.messageOverhead <= QuakeProtocol.maximumMessage else {
            throw ChannelOverflow()
        }
        enqueue(ChannelMessage(isReliable: true, bytes: bytes), to: end.far)
        canSend[end] = false
    }

    /// `Loop_SendUnreliableMessage`: queues a datagram, or drops it when the far end is full.
    /// Returns whether it was queued.
    @discardableResult
    public mutating func sendUnreliable(_ bytes: [UInt8], from end: End) -> Bool {
        // WinQuake counts the type byte and the length but not the alignment here.
        guard (queuedBytes[end.far] ?? 0) + bytes.count + 3 <= QuakeProtocol.maximumMessage else { return false }
        enqueue(ChannelMessage(isReliable: false, bytes: bytes), to: end.far)
        return true
    }

    /// `Loop_GetMessage`: the oldest message waiting at `end`. Reading a reliable message lets
    /// the far end send its next one.
    public mutating func receive(at end: End) -> ChannelMessage? {
        guard let message = queues[end]?.first else { return nil }
        queues[end]?.removeFirst()
        queuedBytes[end, default: 0] -= Self.alignedSize(of: message.bytes.count)
        if message.isReliable { canSend[end.far] = true }
        return message
    }

    /// Whether messages are waiting at `end`.
    public func hasMessages(at end: End) -> Bool { !(queues[end]?.isEmpty ?? true) }

    private mutating func enqueue(_ message: ChannelMessage, to end: End) {
        queues[end, default: []].append(message)
        queuedBytes[end, default: 0] += Self.alignedSize(of: message.bytes.count)
    }

    /// `IntAlign(length + 4)`: each queued message occupies a multiple of four bytes.
    static func alignedSize(of length: Int) -> Int {
        (length + messageOverhead + 3) & ~3
    }
}

/// A reliable message would not fit in the receiver's queue (`Loop_SendMessage: overflow`).
public struct ChannelOverflow: Error, Sendable, Equatable {
    public init() {}
}
