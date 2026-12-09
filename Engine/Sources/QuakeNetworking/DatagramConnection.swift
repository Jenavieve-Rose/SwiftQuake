// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake net_dgrm.c (Datagram_GetMessage, Datagram_SendMessage,
// Datagram_SendUnreliableMessage, Datagram_Close) and net_main.c (NET_GetMessage's timeout,
// net_messagetimeout).

/// One NetQuake connection over a datagram socket (`qsocket_t` on a LAN driver): a socket that
/// talks only to `peer`, and the reliable channel that sequences what goes over it.
public struct DatagramConnection: Sendable {
    /// `net_messagetimeout`: a connection silent this long, in seconds, is closed.
    public static let messageTimeout = 300.0

    /// The address at the far end (`sock->addr`).
    public let peer: NetworkAddress
    /// When the connection was made, in the owner's clock (`connecttime`).
    public let connectTime: Double
    public private(set) var isClosed = false
    private let socket: any DatagramSocket
    private var channel: ReliableChannel
    private var lastMessageTime: Double

    /// A connection on `socket`, which it now owns, to `peer`.
    public init(socket: any DatagramSocket, peer: NetworkAddress, at time: Double, channel: ReliableChannel = .init()) {
        self.socket = socket
        self.peer = peer
        self.channel = channel
        connectTime = time
        lastMessageTime = time
    }

    /// The local port the connection sends from.
    public var localPort: UInt16 { socket.localPort }

    /// `NET_GetMessage`: the next complete message, `.idle` when none has arrived, or `.closed`
    /// when the connection is closed or has been silent for `messageTimeout`. Packets from any
    /// other address and packets that are not game packets are dropped.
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

    /// `NET_CanSendMessage`.
    public mutating func canSendReliable(at time: Double) -> Bool {
        guard !isClosed else { return false }
        defer { flush() }
        return channel.canSendReliable(at: time)
    }

    /// `NET_SendMessage`.
    public mutating func sendReliable(_ message: [UInt8], at time: Double) throws(ChannelError) {
        guard !isClosed else { throw .closed }
        try channel.sendReliable(message, at: time)
        flush()
    }

    /// `NET_SendUnreliableMessage`.
    public mutating func sendUnreliable(_ message: [UInt8]) throws(ChannelError) {
        guard !isClosed else { throw .closed }
        try channel.sendUnreliable(message)
        flush()
    }

    /// `NET_Close`: the socket is closed and the connection reads nothing more.
    public mutating func close() {
        guard !isClosed else { return }
        isClosed = true
        socket.close()
    }

    private mutating func flush() {
        for datagram in channel.takeOutgoing() { socket.send(datagram.encoded, to: peer) }
    }
}

/// What reading a connection found.
public enum ConnectionEvent: Sendable, Equatable {
    case message(ChannelMessage)
    /// Nothing complete has arrived.
    case idle
    /// The connection is gone: closed, timed out or unreadable (`NET_GetMessage` returned -1).
    case closed
}
