// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake net_main.c (NET_CheckNewConnections, NET_GetMessage,
// NET_SendMessage, NET_SendUnreliableMessage, NET_CanSendMessage, NET_Close, NET_NewQSocket's
// connection limit): the server's view of every connection, local or over the network.

/// Which connection a client slot uses.
///
/// ``ServerNetwork/acceptConnection(server:)`` returns one when a player connects, and every other
/// ``ServerNetwork`` method takes one to say which player it means.
///
/// ```swift
/// if let connection = network.acceptConnection(server: advertisement) {
///     network.sendReliableFirst(serverInfo, to: connection)
/// }
/// ```
public enum ConnectionID: Hashable, Sendable {
    /// The player on this machine, through the loopback channel (driver 0).
    case loopback

    /// A player over the network, numbered in order of arrival.
    ///
    /// - Parameter number: The connection's number, counting from 0 since the ``ServerNetwork`` was made.
    case datagram(Int)
}

/// The server's connections: the loopback channel to the local player and, while listening, a
/// datagram connection for each player over the network.
///
/// Time is the host's real time in seconds; set `time` before each frame's calls.
///
/// The server calls ``acceptConnection(server:)`` each frame to admit players, then reads each
/// connection with ``receive(from:)`` and sends with ``sendReliable(_:to:)`` and
/// ``sendUnreliable(_:to:)``. Network connections are numbered by arrival, and a closed connection's
/// number isn't reused.
///
/// ```swift
/// var network = ServerNetwork()
/// try network.listen(on: UDPTransport(), port: NetworkAddress.defaultPort)
/// network.time = hostRealTime
/// if let connection = network.acceptConnection(server: advertisement) {
///     print(network.address(of: connection))
/// }
/// ```
public struct ServerNetwork: Sendable {
    /// The host's real time in seconds (`net_time`), which the caller sets before each frame's calls.
    public var time = 0.0

    /// The loopback channel; the local client reads and writes its other end.
    public var loopback: LoopbackChannel?

    /// The listener that admits players over the network, or `nil` while the server isn't listening.
    public private(set) var listener: DatagramListener?

    /// The open network connections, keyed by the number in their ``ConnectionID/datagram(_:)``.
    private var remotes: [Int: DatagramConnection] = [:]

    /// The number the next network connection gets.
    private var nextRemote = 0

    /// A Boolean value that indicates whether the local client's connection has been accepted and not closed.
    private var isLoopbackAccepted = false
    /// Reliable messages that go before anything else on their connection.
    private var waiting: [ConnectionID: [UInt8]] = [:]
    /// This machine's address as other players reach it, for server queries.
    public var localAddress = "127.0.0.1"

    /// Creates a server network with no connections, not listening.
    public init() {}

    /// A Boolean value that indicates whether the server takes players over the network (`listening`).
    public var isListening: Bool { listener != nil }

    /// Starts taking new players over the network on `port`, as `Datagram_Listen(true)` does.
    ///
    /// Stops any earlier listener first.
    ///
    /// - Parameters:
    ///   - network: The network to open the listening socket on.
    ///   - port: The UDP port to listen on.
    /// - Throws: ``NetworkFailure`` when the port can't be opened.
    public mutating func listen(on network: any DatagramNetwork, port: UInt16) throws(NetworkFailure) {
        stopListening()
        listener = try DatagramListener(network: network, port: port)
    }

    /// Stops taking new players over the network, as `Datagram_Listen(false)` does.
    ///
    /// Players already connected stay connected.
    public mutating func stopListening() {
        listener?.close()
        listener = nil
    }

    /// Accepts the local client first, then the next network client the listener admits
    /// (`NET_CheckNewConnections`).
    ///
    /// Call it each frame until it returns `nil`. It also answers server queries from the network.
    ///
    /// - Parameter server: The game's description for clients that ask. Its connection list is
    ///   filled in here.
    /// - Returns: The new connection, or `nil` if no client was admitted this call.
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

    /// Reads the server's side of a connection, as `NET_GetMessage` does.
    ///
    /// - Parameter connection: The connection to read.
    /// - Returns: What the connection produced: a message, nothing yet, or that it closed. A connection
    ///   that doesn't exist reports closed.
    public mutating func receive(from connection: ConnectionID) -> ConnectionEvent {
        switch connection {
        case .loopback:
            guard loopback != nil else { return .closed }
            return loopback?.receive(at: .server).map(ConnectionEvent.message) ?? .idle
        case .datagram(let number):
            return remotes[number]?.receive(at: time) ?? .closed
        }
    }

    /// Returns whether a connection can take a reliable message now, as `NET_CanSendMessage` does.
    ///
    /// A message waiting to go first is sent as soon as the channel is free.
    ///
    /// - Parameter connection: The connection to ask about.
    /// - Returns: `true` if a reliable message may be sent now. It is `false` while a message waiting to
    ///   go first occupies the channel, and for a connection that doesn't exist.
    public mutating func canSendReliable(to connection: ConnectionID) -> Bool {
        guard let first = waiting[connection] else { return isChannelFree(connection) }
        guard isChannelFree(connection) else { return false }
        waiting[connection] = nil
        try? sendReliable(first, to: connection)
        return false
    }

    /// Sends `message` before any later reliable message, now if the channel is free or else as soon as it
    /// is.
    ///
    /// This does the work of `NET_SendToAll` for one connection, without waiting. Messages
    /// queued this way for one connection are joined into one reliable message.
    ///
    /// - Parameters:
    ///   - message: The message's contents.
    ///   - connection: The connection to send on.
    public mutating func sendReliableFirst(_ message: [UInt8], to connection: ConnectionID) {
        if waiting[connection] == nil, isChannelFree(connection), (try? sendReliable(message, to: connection)) != nil {
            return
        }
        waiting[connection, default: []] += message
    }

    /// Returns `true` if the connection's channel can take a reliable message now.
    ///
    /// - Parameter connection: The connection to ask about.
    /// - Returns: `true` if the channel is free; `false` if it is busy or the connection doesn't exist.
    private mutating func isChannelFree(_ connection: ConnectionID) -> Bool {
        switch connection {
        case .loopback: loopback?.canSendReliable(from: .server) ?? false
        case .datagram(let number): remotes[number]?.canSendReliable(at: time) ?? false
        }
    }

    /// Sends a reliable message on a connection (`NET_SendMessage`).
    ///
    /// - Parameters:
    ///   - message: The message's contents.
    ///   - connection: The connection to send on.
    /// - Throws: ``ChannelError/closed`` when the connection doesn't exist, ``ChannelError/badLength``
    ///   when a loopback queue overflows or a network message is empty or too long, and
    ///   ``ChannelError/busy`` when a network connection's last message isn't acknowledged.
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

    /// Sends a message that may be lost on a connection (`NET_SendUnreliableMessage`).
    ///
    /// - Parameters:
    ///   - message: The message's contents.
    ///   - connection: The connection to send on.
    /// - Returns: `true` if the message was sent; otherwise, `false`.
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

    /// Returns the address a connection comes from, `LOCAL` for loopback (`qsocket_t.address`).
    ///
    /// - Parameter connection: The connection to describe.
    /// - Returns: `LOCAL`, the peer as `host:port`, or an empty string if the connection doesn't exist.
    public func address(of connection: ConnectionID) -> String {
        switch connection {
        case .loopback: "LOCAL"
        case .datagram(let number): remotes[number].map { "\($0.peer)" } ?? ""
        }
    }

    /// Closes a connection and drops any message waiting to go first (`NET_Close`).
    ///
    /// - Parameter connection: The connection to close.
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
