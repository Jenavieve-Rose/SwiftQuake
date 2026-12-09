// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake net_main.c (NET_CheckNewConnections, NET_GetMessage,
// NET_SendMessage, NET_SendUnreliableMessage, NET_CanSendMessage, NET_Close, NET_NewQSocket's
// connection limit): the server's view of every connection, local or over the network.

/// Which connection a client slot uses.
public enum ConnectionID: Hashable, Sendable {
    /// The player on this machine, through the loopback channel (driver 0).
    case loopback
    /// A player over the network, numbered in order of arrival.
    case datagram(Int)
}

/// The server's connections: the loopback channel to the local player and, while listening, a
/// datagram connection for each player over the network.
///
/// Time is the host's real time in seconds; set `time` before each frame's calls.
public struct ServerNetwork: Sendable {
    /// `net_time`.
    public var time = 0.0
    /// The loopback channel; the local client reads and writes its other end.
    public var loopback: LoopbackChannel?
    public private(set) var listener: DatagramListener?
    private var remotes: [Int: DatagramConnection] = [:]
    private var nextRemote = 0
    private var isLoopbackAccepted = false
    /// Reliable messages that go before anything else on their connection.
    private var waiting: [ConnectionID: [UInt8]] = [:]
    /// This machine's address as other players reach it, for server queries.
    public var localAddress = "127.0.0.1"

    public init() {}

    /// Whether the server takes players over the network (`listening`).
    public var isListening: Bool { listener != nil }

    /// `Datagram_Listen(true)` on `port`. Throws when the port cannot be opened.
    public mutating func listen(on network: any DatagramNetwork, port: UInt16) throws(NetworkFailure) {
        stopListening()
        listener = try DatagramListener(network: network, port: port)
    }

    /// `Datagram_Listen(false)`. Players already connected stay connected.
    public mutating func stopListening() {
        listener?.close()
        listener = nil
    }

    /// The number of open connections (`net_activeconnections`).
    public var connectionCount: Int { remotes.count + (isLoopbackAccepted ? 1 : 0) }

    /// `NET_CheckNewConnections`: the local client first, then the next network client the
    /// listener admits. `server` describes the game for clients that ask; its connection list
    /// is filled in here.
    public mutating func acceptConnection(server: ServerAdvertisement) -> ConnectionID? {
        if loopback?.acceptConnection() == true {
            isLoopbackAccepted = true
            return .loopback
        }
        guard let listener else { return nil }
        var advertisement = server
        advertisement.connections = remotes.values.map { ($0.peer, $0.localPort, $0.connectTime) }
        advertisement.localConnections = isLoopbackAccepted ? 1 : 0
        switch listener.checkNewConnections(at: time, server: advertisement) {
        case .accepted(let connection):
            remotes[nextRemote] = connection
            nextRemote += 1
            return .datagram(nextRemote - 1)
        case .peerReturned(let peer):
            // The old connection closes; its slot is dropped when the server next reads it.
            for (number, connection) in remotes where connection.peer == peer { remotes[number]?.close() }
            return nil
        case nil:
            return nil
        }
    }

    /// `NET_GetMessage` on the server's side of a connection.
    public mutating func receive(from connection: ConnectionID) -> ConnectionEvent {
        switch connection {
        case .loopback:
            guard loopback != nil else { return .closed }
            return loopback?.receive(at: .server).map(ConnectionEvent.message) ?? .idle
        case .datagram(let number):
            return remotes[number]?.receive(at: time) ?? .closed
        }
    }

    /// `NET_CanSendMessage`. A message waiting to go first is sent as soon as the channel is free.
    public mutating func canSendReliable(to connection: ConnectionID) -> Bool {
        guard let first = waiting[connection] else { return isChannelFree(connection) }
        guard isChannelFree(connection) else { return false }
        waiting[connection] = nil
        try? sendReliable(first, to: connection)
        return false
    }

    /// `NET_SendToAll` for one connection, without waiting: `message` goes before any later
    /// reliable message, now if the channel is free or else as soon as it is.
    public mutating func sendReliableFirst(_ message: [UInt8], to connection: ConnectionID) {
        if waiting[connection] == nil, isChannelFree(connection), (try? sendReliable(message, to: connection)) != nil {
            return
        }
        waiting[connection, default: []] += message
    }

    private mutating func isChannelFree(_ connection: ConnectionID) -> Bool {
        switch connection {
        case .loopback: loopback?.canSendReliable(from: .server) ?? false
        case .datagram(let number): remotes[number]?.canSendReliable(at: time) ?? false
        }
    }

    /// `NET_SendMessage`. Throws when the message cannot go: the receiver's queue is full or the
    /// connection is closed.
    public mutating func sendReliable(_ message: [UInt8], to connection: ConnectionID) throws(ChannelError) {
        switch connection {
        case .loopback:
            guard loopback != nil else { throw .closed }
            do {
                try loopback?.sendReliable(message, from: .server)
            } catch {
                throw .badLength
            }
        case .datagram(let number):
            guard remotes[number] != nil else { throw .closed }
            try remotes[number]?.sendReliable(message, at: time)
        }
    }

    /// `NET_SendUnreliableMessage`. Returns whether the message went.
    @discardableResult
    public mutating func sendUnreliable(_ message: [UInt8], to connection: ConnectionID) -> Bool {
        switch connection {
        case .loopback: return loopback?.sendUnreliable(message, from: .server) ?? false
        case .datagram(let number):
            do {
                try remotes[number]?.sendUnreliable(message)
                return remotes[number] != nil
            } catch {
                return false
            }
        }
    }

    /// The address a connection comes from (`qsocket_t.address`): `LOCAL` for loopback.
    public func address(of connection: ConnectionID) -> String {
        switch connection {
        case .loopback: "LOCAL"
        case .datagram(let number): remotes[number].map { "\($0.peer)" } ?? ""
        }
    }

    /// When a connection was made, in `time`'s clock.
    public func connectTime(of connection: ConnectionID) -> Double {
        switch connection {
        case .loopback: 0
        case .datagram(let number): remotes[number]?.connectTime ?? 0
        }
    }

    /// `NET_Close`.
    public mutating func close(_ connection: ConnectionID) {
        waiting[connection] = nil
        switch connection {
        case .loopback: isLoopbackAccepted = false
        case .datagram(let number):
            var removed = remotes.removeValue(forKey: number)
            removed?.close()
        }
    }

    /// Closes every connection and stops listening, as `NET_Shutdown` does.
    public mutating func closeAll() {
        for number in remotes.keys { close(.datagram(number)) }
        stopListening()
        loopback = nil
        isLoopbackAccepted = false
    }
}
