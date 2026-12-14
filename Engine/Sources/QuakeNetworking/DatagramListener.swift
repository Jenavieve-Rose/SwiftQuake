// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake net_dgrm.c (_Datagram_CheckNewConnections, Datagram_Listen) and
// net_main.c (NET_CheckNewConnections).

/// The server's control socket (port 26000 by default): it answers questions about the server and
/// opens a connection, on a port of its own, for each client that asks to join.
///
/// The server calls ``checkNewConnections(at:server:)`` every frame. A request for information is
/// answered on the spot; a request to join is either refused, answered again if it repeats a recent
/// one, or accepted by opening a second socket whose port goes back to the client in `accept`. That
/// second socket becomes the server's ``DatagramConnection`` to the client.
///
/// ```swift
/// let listener = try DatagramListener(network: transport)
/// if case .accepted(let connection)? = listener.checkNewConnections(at: realTime, server: advertisement) {
///     clients.append(connection)
/// }
/// ```
public struct DatagramListener: Sendable {
    /// A connection request repeated within this many seconds gets the same answer again.
    public static let duplicateWindow = 2.0

    /// The network the control socket and each client's socket are opened on.
    private let network: any DatagramNetwork

    /// The control socket that requests arrive on.
    private let socket: any DatagramSocket

    /// Opens the control socket on `port` (`Datagram_Listen(true)`).
    ///
    /// - Parameters:
    ///   - network: The network to open the socket on.
    ///   - port: The port to listen on; defaults to ``NetworkAddress/defaultPort``. With 0 the system
    ///     chooses, and ``port`` says which.
    /// - Throws: `NetworkFailure` when the socket can't be opened, such as when the port is in use.
    public init(network: any DatagramNetwork, port: UInt16 = NetworkAddress.defaultPort) throws(NetworkFailure) {
        self.network = network
        socket = try network.openSocket(port: port)
    }

    /// The port the control socket listens on.
    public var port: UInt16 { socket.localPort }

    /// Returns what the listener did with the waiting requests, or `nil` if none made or ended a
    /// connection (`_Datagram_CheckNewConnections`).
    ///
    /// Answers every waiting request, one after another, until one accepts a client or finds a client
    /// that has come back, or none are left. Packets that aren't control packets are dropped. An
    /// `accept` needs the request's game name and protocol version to match, and a free slot below
    /// ``ServerAdvertisement/maximumPlayers``.
    ///
    /// - Parameters:
    ///   - time: The current time, in seconds on the owner's clock.
    ///   - server: The running server's state, which the answers are made from.
    /// - Returns: `accepted` with the new connection, `peerReturned` with the client whose old
    ///   connection should be closed, or `nil`.
    public func checkNewConnections(at time: Double, server: ServerAdvertisement) -> ListenerEvent? {
        while let packet = socket.receive() {
            guard case .control(let request)? = try? Datagram(decoding: packet.bytes) else { continue }
            if let event = answer(request, from: packet.source, at: time, server: server) { return event }
        }
        return nil
    }

    /// Closes the control socket (`Datagram_Listen(false)`).
    public func close() {
        socket.close()
    }

    /// Answers one request.
    ///
    /// - Parameters:
    ///   - request: The control message that arrived.
    ///   - client: The address it came from.
    ///   - time: The current time, in seconds on the owner's clock.
    ///   - server: The running server's state.
    /// - Returns: The event a connect request produced, or `nil` for everything else.
    private func answer(
        _ request: ControlMessage, from client: NetworkAddress, at time: Double, server: ServerAdvertisement
    ) -> ListenerEvent? {
        switch request {
        case .serverInfoRequest(let game, _) where game == ControlMessage.gameName:
            reply(.serverInfo(server.description(address: "\(server.address):\(port)")), to: client)
        case .playerInfoRequest(let number):
            guard Int(number) < server.players.count else { return nil }
            var player = server.players[Int(number)]
            player.number = number
            reply(.playerInfo(player), to: client)
        case .ruleInfoRequest(let previous):
            reply(server.rule(after: previous), to: client)
        case .connectRequest(let game, let version) where game == ControlMessage.gameName:
            return connect(client, version: version, at: time, server: server)
        default: break
        }
        return nil
    }

    /// Answers a connect request: refuses it, repeats the earlier answer, or accepts the client.
    ///
    /// - Parameters:
    ///   - client: The address that asked to join.
    ///   - version: The protocol version the client sent.
    ///   - time: The current time, in seconds on the owner's clock.
    ///   - server: The running server's state.
    /// - Returns: `peerReturned` when a client with an open connection asks again after
    ///   ``duplicateWindow``, `accepted` with a new connection, or `nil` when the reply was a refusal or
    ///   a repeat.
    private func connect(
        _ client: NetworkAddress, version: UInt8, at time: Double, server: ServerAdvertisement
    ) -> ListenerEvent? {
        guard version == ControlMessage.protocolVersion else {
            reply(.reject(reason: "Incompatible version.\n"), to: client)
            return nil
        }
        if let existing = server.connections.first(where: { $0.peer == client }) {
            // A repeated request gets the same port; anything later is a player coming back after
            // a crash, whose old connection is closed so their next try gets them in.
            guard time - existing.connectTime < Self.duplicateWindow else { return .peerReturned(client) }
            reply(.accept(port: Int32(existing.localPort)), to: client)
            return nil
        }
        guard server.activeConnections < server.maximumPlayers else {
            reply(.reject(reason: "Server is full.\n"), to: client)
            return nil
        }
        guard let gameSocket = try? network.openSocket(port: 0) else { return nil }
        reply(.accept(port: Int32(gameSocket.localPort)), to: client)
        return .accepted(DatagramConnection(socket: gameSocket, peer: client, at: time))
    }

    /// Sends a control message to a client from the control socket.
    ///
    /// - Parameters:
    ///   - message: The message to send.
    ///   - client: The address to send it to.
    private func reply(_ message: ControlMessage, to client: NetworkAddress) {
        socket.send(Datagram.control(message).encoded, to: client)
    }
}

/// What a listener did with a request.
///
/// ``DatagramListener/checkNewConnections(at:server:)`` returns one when a request made or ended a
/// connection.
public enum ListenerEvent: Sendable {
    /// A new client, with the connection opened for it.
    case accepted(DatagramConnection)
    /// A client already connected asked to connect again: its old connection should be closed.
    case peerReturned(NetworkAddress)
}

/// What the listener needs to know of the running server to answer requests.
///
/// The server builds a fresh one for each call to ``DatagramListener/checkNewConnections(at:server:)``
/// from its own state. The listener reads the descriptive fields to answer information requests and
/// the connection list to decide on connect requests.
///
/// ```swift
/// let advertisement = ServerAdvertisement(
///     address: "192.168.1.4", hostName: "UNNAMED", levelName: "start", maximumPlayers: 8)
/// ```
public struct ServerAdvertisement: Sendable {
    /// This machine's address, as other machines reach it (`my_tcpip_address`).
    public var address: String
    /// The server's name, from the `hostname` variable.
    public var hostName: String
    /// The name of the running level (`sv.name`).
    public var levelName: String
    /// The most players the server allows (`svs.maxclients`).
    public var maximumPlayers: Int
    /// The active players, in client order.
    public var players: [PlayerDescription]
    /// The server variables (`cvar_t.server`), by name, in the order a rule query walks them.
    public var rules: [(name: String, value: String)]
    /// The network connections already open, to recognise a repeated request.
    public var connections: [(peer: NetworkAddress, localPort: UInt16, connectTime: Double)]
    /// Connections that are not on the network: the local player's loopback.
    public var localConnections = 0
    /// The number of open connections, the loopback included (`net_activeconnections`).
    public var activeConnections: Int { connections.count + localConnections }

    /// Creates an advertisement from the server's current state.
    ///
    /// ``localConnections`` starts at 0; set it afterwards if the local player is connected.
    ///
    /// - Parameters:
    ///   - address: This machine's address, as other machines reach it.
    ///   - hostName: The server's name.
    ///   - levelName: The name of the running level.
    ///   - maximumPlayers: The most players the server allows.
    ///   - players: The active players, in client order.
    ///   - rules: The server variables, by name and value.
    ///   - connections: The network connections already open.
    public init(
        address: String, hostName: String, levelName: String, maximumPlayers: Int,
        players: [PlayerDescription] = [], rules: [(name: String, value: String)] = [],
        connections: [(peer: NetworkAddress, localPort: UInt16, connectTime: Double)] = []
    ) {
        self.address = address
        self.hostName = hostName
        self.levelName = levelName
        self.maximumPlayers = maximumPlayers
        self.players = players
        self.rules = rules
        self.connections = connections
    }

    /// Returns the server's description for a `serverInfo` reply.
    ///
    /// - Parameter address: The address and port a client should connect to, as text.
    /// - Returns: The description, with ``activeConnections`` as the player count.
    func description(address: String) -> ServerDescription {
        ServerDescription(
            address: address, hostName: hostName, levelName: levelName,
            playerCount: UInt8(clamping: activeConnections), maximumPlayers: UInt8(clamping: maximumPlayers))
    }

    /// Returns the reply to a rule query (`CCREQ_RULE_INFO`).
    ///
    /// - Parameter previous: The name of the rule the client already has, or empty to ask for the first.
    /// - Returns: `ruleInfo` with the rule after `previous`, or `ruleInfoEnd` when there is none or
    ///   `previous` isn't a rule.
    func rule(after previous: String) -> ControlMessage {
        let start: Int
        if previous.isEmpty {
            start = 0
        } else if let index = rules.firstIndex(where: { $0.name == previous }) {
            start = index + 1
        } else {
            return .ruleInfoEnd
        }
        guard start < rules.count else { return .ruleInfoEnd }
        return .ruleInfo(name: rules[start].name, value: rules[start].value)
    }
}
