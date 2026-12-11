// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake cl_main.c (CL_EstablishConnection, CL_Disconnect, CL_Connect_f),
// net_main.c (NET_Connect, NET_Listen_f, MaxPlayers_f, NET_Port_f), host.c (Host_ShutdownServer,
// Host_FindMaxClients) and net_udp.c (UDP_Init's address report).
import Foundation
import QuakeClient
import QuakeCommands
import QuakeFoundation
import QuakeNetworking
import QuakeServer

/// The client's end of its connection (`cls.netcon`).
enum ClientConnection: Sendable, Equatable {
    /// To the server in this process.
    case loopback
    /// To a server over the network.
    case remote(DatagramConnection)

    static func == (lhs: ClientConnection, rhs: ClientConnection) -> Bool {
        switch (lhs, rhs) {
        case (.loopback, .loopback): true
        case (.remote(let left), .remote(let right)): left.peer == right.peer && left.localPort == right.localPort
        default: false
        }
    }
}

/// `svs.maxclients`, `svs.maxclientslimit`, `listening` and `net_hostport`.
struct MultiplayerSettings: Sendable {
    /// `Host_FindMaxClients` allows four players unless `-listen` asks for more.
    static let defaultClientLimit = 4
    var maximumClients = 1
    var clientLimit = defaultClientLimit
    var isListening = false
    var port = NetworkAddress.defaultPort
}

extension LocalGame {
    // MARK: The client's connection

    /// `NET_CanSendMessage` on the client's connection.
    mutating func canSendReliable() -> Bool {
        switch connection {
        case .loopback: return network.loopback?.canSendReliable(from: .client) ?? false
        case .remote(var remote):
            defer { connection = .remote(remote) }
            return remote.canSendReliable(at: realTime)
        case nil: return false
        }
    }

    /// `NET_SendMessage` on the client's connection.
    mutating func sendReliable(_ message: [UInt8]) throws {
        switch connection {
        case .loopback: try network.loopback?.sendReliable(message, from: .client)
        case .remote(var remote):
            defer { connection = .remote(remote) }
            try remote.sendReliable(message, at: realTime)
        case nil: throw ChannelError.closed
        }
    }

    /// `NET_SendUnreliableMessage` on the client's connection.
    mutating func sendUnreliable(_ message: [UInt8]) {
        switch connection {
        case .loopback: network.loopback?.sendUnreliable(message, from: .client)
        case .remote(var remote):
            try? remote.sendUnreliable(message)
            connection = .remote(remote)
        case nil: break
        }
    }

    /// `NET_GetMessage` on the client's connection.
    mutating func receive() -> ConnectionEvent {
        switch connection {
        case .loopback:
            guard network.loopback != nil else { return .closed }
            guard let message = network.loopback?.receive(at: .client) else { return .idle }
            serverDatagrams?.append(message)
            return .message(message)
        case .remote(var remote):
            defer { connection = .remote(remote) }
            return remote.receive(at: realTime)
        case nil: return .closed
        }
    }

    // MARK: Connecting and disconnecting

    /// `CL_Disconnect`: a network server hears `clc_disconnect`, the connection closes, and a
    /// server running here shuts down.
    mutating func disconnect() {
        stopPlayback()  // CL_Disconnect: `if (cls.demoplayback) CL_StopPlayback ()`.
        connector?.cancel()
        connector = nil
        if case .remote(var remote) = connection {
            try? remote.sendUnreliable([ClientCommand.disconnect.rawValue])
            remote.close()
        }
        connection = nil
        shutDownServer()
        client.connect()
    }

    /// `Host_ShutdownServer`: the players over the network are told and dropped; the loopback
    /// closes. A listening server keeps listening for the next level.
    mutating func shutDownServer() {
        guard var server else { return }
        try? server.shutDown(network: &network)
        consoleOutput += server.takeConsoleOutput()
        self.server = nil
        network.loopback = nil
        if connection == .loopback { connection = nil }
    }

    /// `CL_Connect_f` for a network address: the old game ends and the join request goes out.
    mutating func connect(to text: String) -> String {
        disconnect()
        guard let transport else { return "Host_Error: CL_Connect: connect failed\n" }
        guard let address = NetworkAddress(resolving: text, defaultPort: multiplayer.port) else {
            fail("CL_Connect: connect failed")
            return ""
        }
        do {
            connector = try DatagramConnector(server: address, network: transport, at: realTime)
        } catch {
            fail("CL_Connect: connect failed")
            return "\(error)\n"
        }
        return "trying...\n"
    }

    /// One pass of `_Datagram_Connect`'s wait, once a frame until the server answers.
    mutating func pollConnector() {
        guard var pending = connector else { return }
        switch pending.poll(at: realTime) {
        case .waiting(let output):
            connector = pending
            consoleOutput += output
        case .connected(let remote):
            connector = nil
            consoleOutput += "Connection accepted\n"
            client.connect(to: .remoteServer)
            connection = .remote(remote)
        case .failed(let reason):
            connector = nil
            consoleOutput += reason.hasSuffix("\n") ? reason : reason + "\n"
            fail("CL_Connect: connect failed")
        }
    }

    // MARK: Hosting

    /// `listen`: whether the server takes players over the network.
    mutating func setListening(_ command: ConsoleCommand) -> String {
        guard let argument = command.arguments.first else {
            return "\"listen\" is \"\(network.isListening ? 1 : 0)\"\n"
        }
        multiplayer.isListening = QuakeNumber.leadingInteger(of: argument) != 0
        return applyListening()
    }

    /// Opens or closes the server's control port to match `multiplayer.isListening`.
    mutating func applyListening() -> String {
        guard multiplayer.isListening, let transport else {
            network.stopListening()
            return ""
        }
        guard !network.isListening || network.listener?.port != multiplayer.port else { return "" }
        do {
            try network.listen(on: transport, port: multiplayer.port)
            network.localAddress = NetworkAddress.localHost() ?? "127.0.0.1"
            return "UDP Initialized\nTCP/IP address \(network.localAddress)\n"
        } catch {
            multiplayer.isListening = false
            return "\(error)\n"
        }
    }

    /// `MaxPlayers_f`.
    mutating func setMaximumPlayers(_ command: ConsoleCommand, variables: inout ConsoleVariables) -> String {
        guard let argument = command.arguments.first else {
            return "\"maxplayers\" is \"\(multiplayer.maximumClients)\"\n"
        }
        guard server == nil else { return "maxplayers can not be changed while a server is running.\n" }
        var count = max(Int(QuakeNumber.leadingInteger(of: argument)), 1)
        var output = ""
        if count > multiplayer.clientLimit {
            count = multiplayer.clientLimit
            output += "\"maxplayers\" set to \"\(count)\"\n"
        }
        multiplayer.maximumClients = count
        multiplayer.isListening = count > 1
        output += applyListening()
        variables.set("deathmatch", to: count == 1 ? "0" : "1")
        return output
    }

    /// `NET_Port_f`.
    mutating func setPort(_ command: ConsoleCommand) -> String {
        guard let argument = command.arguments.first else { return "\"port\" is \"\(multiplayer.port)\"\n" }
        let number = QuakeNumber.leadingInteger(of: argument)
        guard (1...65534).contains(number) else { return "Bad value, must be between 1 and 65534\n" }
        multiplayer.port = UInt16(number)
        return applyListening()
    }

    /// `Host_Status_f` on the server.
    func status() -> String {
        guard let server else { return "" }
        let players = server.players(on: network)
        var text = "host:    \(serverHostName)\nversion: 1.09\n"
        if network.isListening { text += "tcp/ip:  \(network.localAddress)\n" }
        text += "map:     \(server.levelName)\n"
        text += "players: \(players.count) active (\(server.maximumClients) max)\n\n"
        for player in players {
            let seconds = Int(player.connectedTime)
            let clock = String(format: "%2d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
            let name = player.name.padding(toLength: 16, withPad: " ", startingAt: 0)
            text +=
                "#\(String(format: "%-2d", Int(player.number) + 1)) \(name)  \(String(format: "%3d", player.frags))  \(clock)\n"
            text += "   \(player.address)\n"
        }
        return text
    }

    private var serverHostName: String { server?.consoleVariables["hostname"] ?? "UNNAMED" }
}
