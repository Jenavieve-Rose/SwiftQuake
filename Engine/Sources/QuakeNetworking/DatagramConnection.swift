// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake net_dgrm.c (Datagram_GetMessage, Datagram_SendMessage,
// Datagram_SendUnreliableMessage, Datagram_Close) and net_main.c (NET_GetMessage's timeout,
// net_messagetimeout).

/// One NetQuake connection over a datagram socket (`qsocket_t` on a LAN driver): a socket that
/// talks only to `peer`, and the reliable channel that sequences what goes over it.
///
/// A ``DatagramConnector`` makes the client's connection when a server accepts it, and a
/// ``DatagramListener`` makes the server's for each client it accepts. The owner calls ``receive(at:)``
/// every frame, which also retransmits and sends what the channel has queued; sending goes through
/// ``sendReliable(_:at:)`` and ``sendUnreliable(_:)``. Times are seconds on the owner's clock, and the
/// connection never reads a clock itself.
///
/// ```swift
/// switch connection.receive(at: realTime) {
/// case .message(let message): handle(message.bytes, reliable: message.isReliable)
/// case .idle: break
/// case .closed: dropClient()
/// }
/// try connection.sendReliable(bytes, at: realTime)
/// ```
public struct DatagramConnection: Sendable {
    /// `net_messagetimeout`: a connection silent this long, in seconds, is closed.
    public static let messageTimeout = 300.0

    /// The address at the far end (`sock->addr`).
    public let peer: NetworkAddress
    /// When the connection was made, in the owner's clock (`connecttime`).
    public let connectTime: Double
    /// A Boolean value that indicates whether the connection has been closed.
    ///
    /// A closed connection reads nothing and refuses to send.
    public private(set) var isClosed = false

    /// The socket the connection sends and receives on.
    private let socket: any DatagramSocket

    /// The sequencing, acknowledgement and retransmission state of the connection.
    private var channel: ReliableChannel

    /// The time the last complete message arrived, or the connection was made, in the owner's clock.
    private var lastMessageTime: Double

    /// Creates a connection on `socket`, which it now owns, to `peer`.
    ///
    /// - Parameters:
    ///   - socket: The socket to send and receive on; the connection closes it with ``close()``.
    ///   - peer: The address the connection talks to; packets from any other address are dropped.
    ///   - time: The current time, in seconds on the owner's clock.
    ///   - channel: The channel to start from; defaults to a new one.
    public init(socket: any DatagramSocket, peer: NetworkAddress, at time: Double, channel: ReliableChannel = .init()) {
        self.socket = socket
        self.peer = peer
        self.channel = channel
        connectTime = time
        lastMessageTime = time
    }

    /// The local port the connection sends from.
    ///
    /// The listener tells a client this port in `accept`, and compares it to recognise a repeated request.
    public var localPort: UInt16 { socket.localPort }

    /// Returns the next complete message, `.idle` when none has arrived, or `.closed` when the connection
    /// is closed or has been silent for ``messageTimeout`` (`NET_GetMessage`).
    ///
    /// Each call also retransmits an unacknowledged fragment that is due, sends the next fragment of a
    /// long reliable message, and sends the acknowledgements that arriving packets called for. Packets
    /// from any other address and packets that are not game packets are dropped. A connection that goes
    /// silent for too long is closed by this call.
    ///
    /// - Parameter time: The current time, in seconds on the owner's clock.
    /// - Returns: A message, or why there isn't one.
    public mutating func receive(at time: Double) -> ConnectionEvent {
        guard !isClosed else { return .closed }
        channel.retransmitIfDue(at: time)
        var message: ChannelMessage?
        while message == nil, let packet = socket.receive() {
            guard packet.source == peer, let datagram = try? Datagram(decoding: packet.bytes) else { continue }
            message = channel.receive(datagram)
        }
        channel.sendDueFragment(at: time)
        flush()
        if let message {
            lastMessageTime = time
            return .message(message)
        }
        if time - lastMessageTime > Self.messageTimeout {
            close()
            return .closed
        }
        return .idle
    }

    /// Returns `true` if a reliable message can be sent now; otherwise, `false` (`NET_CanSendMessage`).
    ///
    /// It is `false` while the last reliable message is still unacknowledged, and once the connection
    /// is closed.
    ///
    /// - Parameter time: The current time, in seconds on the owner's clock.
    /// - Returns: Whether ``sendReliable(_:at:)`` would be accepted.
    public mutating func canSendReliable(at time: Double) -> Bool {
        guard !isClosed else { return false }
        defer { flush() }
        return channel.canSendReliable(at: time)
    }

    /// Sends a message that is delivered, in order, however many packets it takes (`NET_SendMessage`).
    ///
    /// Only one reliable message is in flight at a time: send the next only when ``canSendReliable(at:)``
    /// is `true`.
    ///
    /// - Parameters:
    ///   - message: The message bytes, up to 8,192.
    ///   - time: The current time, in seconds on the owner's clock.
    /// - Throws: `ChannelError.closed` when the connection is closed, `ChannelError.busy` when the
    ///   last reliable message isn't acknowledged yet, and `ChannelError.badLength` when `message` is
    ///   empty or too long.
    public mutating func sendReliable(_ message: [UInt8], at time: Double) throws(ChannelError) {
        guard !isClosed else { throw .closed }
        try channel.sendReliable(message, at: time)
        flush()
    }

    /// Sends a message that may be lost, in one packet (`NET_SendUnreliableMessage`).
    ///
    /// - Parameter message: The message bytes, up to 1,024.
    /// - Throws: `ChannelError.closed` when the connection is closed, and `ChannelError.badLength` when
    ///   `message` is empty or too long.
    public mutating func sendUnreliable(_ message: [UInt8]) throws(ChannelError) {
        guard !isClosed else { throw .closed }
        try channel.sendUnreliable(message)
        flush()
    }

    /// Closes the socket, after which the connection reads nothing more (`NET_Close`).
    public mutating func close() {
        guard !isClosed else { return }
        isClosed = true
        socket.close()
    }

    /// Sends every packet the channel has queued to the peer.
    private mutating func flush() {
        for datagram in channel.takeOutgoing() { socket.send(datagram.encoded, to: peer) }
    }
}

/// What reading a connection found.
///
/// ``DatagramConnection/receive(at:)`` returns one each time it is called.
///
/// ```swift
/// if case .message(let message) = connection.receive(at: realTime) {
///     parse(message.bytes)
/// }
/// ```
public enum ConnectionEvent: Sendable, Equatable {
    /// A complete message arrived, reliable or not.
    case message(ChannelMessage)

    /// Nothing complete has arrived.
    case idle
    /// The connection is gone: closed, timed out or unreadable (`NET_GetMessage` returned -1).
    case closed
}
