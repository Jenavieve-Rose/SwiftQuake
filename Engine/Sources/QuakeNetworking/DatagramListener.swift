// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake net_dgrm.c (_Datagram_CheckNewConnections, Datagram_Listen) and
// net_main.c (NET_CheckNewConnections).

/// The server's control socket (port 26000 by default): it answers questions about the server and
/// opens a connection, on a port of its own, for each client that asks to join.
public struct DatagramListener: Sendable {
    /// A connection request repeated within this many seconds gets the same answer again.
    public static let duplicateWindow = 2.0

    private let network: any DatagramNetwork
    private let socket: any DatagramSocket

    /// `Datagram_Listen(true)`: opens the control socket on `port`.
    public init(network: any DatagramNetwork, port: UInt16 = NetworkAddress.defaultPort) throws(NetworkFailure) {
        self.network = network
        socket = try network.openSocket(port: port)
    }

    public var port: UInt16 { socket.localPort }

    /// `_Datagram_CheckNewConnections`: answers waiting requests until one makes or ends a
    /// connection, or none are left.
    public func checkNewConnections(at time: Double, server: ServerAdvertisement) -> ListenerEvent? {
        while let packet = socket.receive() {
            guard case .control(let request)? = try? Datagram(decoding: packet.bytes) else { continue }
            if let event = answer(request, from: packet.source, at: time, server: server) { return event }
        }
        return nil
    }

    /// `Datagram_Listen(false)`.
    public func close() {
        socket.close()
    }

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

    private func reply(_ message: ControlMessage, to client: NetworkAddress) {
        socket.send(Datagram.control(message).encoded, to: client)
    }
}

/// What a listener did with a request.
public enum ListenerEvent: Sendable {
    /// A new client, with the connection opened for it.
    case accepted(DatagramConnection)
    /// A client already connected asked to connect again: its old connection should be closed.
    case peerReturned(NetworkAddress)
}

/// What the listener needs to know of the running server to answer requests.
public struct ServerAdvertisement: Sendable {
    /// This machine's address, as other machines reach it (`my_tcpip_address`).
    public var address: String
    /// `hostname`.
    public var hostName: String
    /// `sv.name`.
    public var levelName: String
    /// `svs.maxclients`.
    public var maximumPlayers: Int
    /// The active players, in client order.
    public var players: [PlayerDescription]
    /// The server variables (`cvar_t.server`), by name, in the order a rule query walks them.
    public var rules: [(name: String, value: String)]
    /// The network connections already open, to recognise a repeated request.
    public var connections: [(peer: NetworkAddress, localPort: UInt16, connectTime: Double)]
    /// Connections that are not on the network: the local player's loopback.
    public var localConnections = 0
    /// `net_activeconnections`: every open connection, the loopback included.
    public var activeConnections: Int { connections.count + localConnections }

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

    func description(address: String) -> ServerDescription {
        ServerDescription(
            address: address, hostName: hostName, levelName: levelName,
            playerCount: UInt8(clamping: activeConnections), maximumPlayers: UInt8(clamping: maximumPlayers))
    }

    /// `CCREQ_RULE_INFO`: the rule after `previous`, the first for an empty name, or the end.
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
