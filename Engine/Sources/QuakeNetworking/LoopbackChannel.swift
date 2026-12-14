// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake net_loop.c (Loop_Connect, Loop_CheckNewConnections, Loop_GetMessage,
// Loop_SendMessage, Loop_SendUnreliableMessage, Loop_CanSendMessage) and net_main.c.
import QuakeFoundation

/// A message as a connection delivers it.
///
/// Reliable messages arrive in order and are never lost; unreliable ones may be dropped when the
/// receiver falls behind. ``LoopbackChannel`` and ``ReliableChannel`` both hand these to their owner
/// when a message arrives.
///
/// ```swift
/// if let message = channel.receive(at: .server), message.isReliable {
///     parse(message.bytes)
/// }
/// ```
public struct ChannelMessage: Sendable, Equatable {
    /// A Boolean value that indicates whether the message was sent reliably.
    public var isReliable: Bool

    /// The message's contents, without any packet header.
    public var bytes: [UInt8]

    /// Creates a message.
    ///
    /// - Parameters:
    ///   - isReliable: Whether the message was sent reliably.
    ///   - bytes: The message's contents.
    public init(isReliable: Bool, bytes: [UInt8]) {
        self.isReliable = isReliable
        self.bytes = bytes
    }
}

/// The two ends of a connection inside one process, as WinQuake's loopback driver joins a local
/// client to its own server.
///
/// Each end has a receive queue holding at most `QuakeProtocol.maximumMessage` bytes. After an
/// end sends a reliable message it may not send another until the far end has read it. A message
/// takes its length rounded up to a multiple of four, plus four bytes, of the queue.
///
/// The client creates the channel with ``connect()``, which leaves a connection pending; the server
/// calls ``acceptConnection()`` to take it. Then each side sends from its own ``End`` and receives
/// at its own ``End``.
///
/// ```swift
/// var channel = LoopbackChannel.connect()
/// _ = channel.acceptConnection()
/// try channel.sendReliable([1, 2, 3], from: .client)
/// let message = channel.receive(at: .server)
/// ```
public struct LoopbackChannel: Sendable {
    /// One of the two ends of the channel.
    ///
    /// Each end sends to the other, and has its own receive queue. ``far`` gives the end a message goes to.
    ///
    /// ```swift
    /// LoopbackChannel.End.client.far  // .server
    /// ```
    public enum End: Sendable, CaseIterable {
        /// The local player's end.
        case client

        /// The server's end.
        case server

        /// The opposite end: the one that receives what this end sends.
        public var far: End { self == .client ? .server : .client }
    }

    /// Bytes of queue each message takes besides its body: type, length and alignment.
    static let messageOverhead = 4

    /// The messages waiting at each end, oldest first.
    private var queues: [End: [ChannelMessage]] = [.client: [], .server: []]
    /// The queue space each end's waiting messages take, each message rounded up by ``alignedSize(of:)``.
    private var queuedBytes: [End: Int] = [.client: 0, .server: 0]
    /// Whether each end may send a reliable message: false from the send until the far end reads it.
    private var canSend: [End: Bool] = [.client: true, .server: true]
    /// A Boolean value that indicates whether the client has connected and the server has not yet accepted it
    /// (`localconnectpending`).
    public private(set) var isConnectionPending = false

    /// Creates a channel with no connection pending.
    public init() {}

    /// Returns a fresh pair of sockets, waiting for the server to accept the client (`Loop_Connect`).
    ///
    /// - Returns: A channel whose ``isConnectionPending`` is `true`.
    public static func connect() -> LoopbackChannel {
        var channel = LoopbackChannel()
        channel.isConnectionPending = true
        return channel
    }

    /// Accepts the pending client once, as `Loop_CheckNewConnections` does.
    ///
    /// - Returns: `true` if a client was pending; otherwise, `false`. A second call returns `false`.
    public mutating func acceptConnection() -> Bool {
        defer { isConnectionPending = false }
        return isConnectionPending
    }

    /// Returns `true` if `end` may send a reliable message now; otherwise, `false` (`Loop_CanSendMessage`).
    ///
    /// - Parameter end: The end that wants to send.
    /// - Returns: `true` if `end`'s last reliable message has been read by the far end; otherwise, `false`.
    public func canSendReliable(from end: End) -> Bool { canSend[end] ?? false }

    /// Queues a reliable message for the far end (`Loop_SendMessage`).
    ///
    /// `end` can't send another reliable message until the far end has read this one (see
    /// ``canSendReliable(from:)``). WinQuake treats an overflow as a fatal error.
    ///
    /// - Parameters:
    ///   - bytes: The message's contents.
    ///   - end: The end that sends the message.
    /// - Throws: ``ChannelOverflow`` when the far end's queue would hold more than
    ///   `QuakeProtocol.maximumMessage` bytes.
    public mutating func sendReliable(_ bytes: [UInt8], from end: End) throws(ChannelOverflow) {
        guard (queuedBytes[end.far] ?? 0) + bytes.count + Self.messageOverhead <= QuakeProtocol.maximumMessage else {
            throw ChannelOverflow()
        }
        enqueue(ChannelMessage(isReliable: true, bytes: bytes), to: end.far)
        canSend[end] = false
    }

    /// Queues a datagram, or drops it when the far end is full (`Loop_SendUnreliableMessage`).
    ///
    /// - Parameters:
    ///   - bytes: The datagram's contents.
    ///   - end: The end that sends the datagram.
    /// - Returns: `true` if the datagram was queued; otherwise, `false`.
    @discardableResult
    public mutating func sendUnreliable(_ bytes: [UInt8], from end: End) -> Bool {
        // WinQuake counts the type byte and the length but not the alignment here.
        guard (queuedBytes[end.far] ?? 0) + bytes.count + 3 <= QuakeProtocol.maximumMessage else { return false }
        enqueue(ChannelMessage(isReliable: false, bytes: bytes), to: end.far)
        return true
    }

    /// Removes and returns the oldest message waiting at `end` (`Loop_GetMessage`).
    ///
    /// Reading a reliable message lets the far end send its next one.
    ///
    /// - Parameter end: The end that reads.
    /// - Returns: The oldest message, or `nil` if none is waiting.
    public mutating func receive(at end: End) -> ChannelMessage? {
        guard let message = queues[end]?.first else { return nil }
        queues[end]?.removeFirst()
        queuedBytes[end, default: 0] -= Self.alignedSize(of: message.bytes.count)
        if message.isReliable { canSend[end.far] = true }
        return message
    }

    /// Returns `true` if messages are waiting at `end`.
    ///
    /// - Parameter end: The end to look at.
    /// - Returns: `true` if `end`'s queue isn't empty; otherwise, `false`.
    public func hasMessages(at end: End) -> Bool { !(queues[end]?.isEmpty ?? true) }

    /// Appends `message` to the queue at `end` and adds its size to that queue's byte count.
    ///
    /// - Parameters:
    ///   - message: The message to queue.
    ///   - end: The end that will receive it.
    private mutating func enqueue(_ message: ChannelMessage, to end: End) {
        queues[end, default: []].append(message)
        queuedBytes[end, default: 0] += Self.alignedSize(of: message.bytes.count)
    }

    /// Returns the queue space a message occupies, a multiple of four bytes (`IntAlign(length + 4)`).
    ///
    /// - Parameter length: The message body's length in bytes.
    /// - Returns: The queue space the message takes, in bytes: `length` plus ``messageOverhead``, rounded up
    ///   to a multiple of four.
    static func alignedSize(of length: Int) -> Int {
        (length + messageOverhead + 3) & ~3
    }
}

/// The error thrown when a reliable message would not fit in the receiver's queue
/// (`Loop_SendMessage: overflow`).
///
/// ``LoopbackChannel/sendReliable(_:from:)`` throws it. ``ServerNetwork`` turns it into
/// ``ChannelError/badLength``.
///
/// ```swift
/// do {
///     try channel.sendReliable(bytes, from: .server)
/// } catch {
///     // The client's queue is full; WinQuake would stop with an error here.
/// }
/// ```
public struct ChannelOverflow: Error, Sendable, Equatable {
    /// Creates the error.
    public init() {}
}
