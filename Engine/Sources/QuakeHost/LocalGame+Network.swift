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
///
/// `LocalGame` holds one in `connection` while the client is connected, and `nil` otherwise. A single-player
/// game and a game the player hosts connect through ``loopback``; joining someone else's server uses
/// ``remote(_:)``.
///
/// ```swift
/// switch game.connection {
/// case .loopback: print("playing here")
/// case .remote(let connection): print("joined \(connection.peer)")
/// case nil: print("not connected")
/// }
/// ```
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
///
/// `LocalGame` keeps one in `multiplayer`. The `maxplayers`, `listen` and `port` commands change it, and
/// ``LocalGame/applyListening()`` opens or closes the control port to match.
///
/// ```swift
/// var settings = MultiplayerSettings()
/// settings.maximumClients = 4
/// settings.isListening = true
/// ```
struct MultiplayerSettings: Sendable {
    /// The number of players allowed unless `-listen` asks for more (`Host_FindMaxClients`).
    static let defaultClientLimit = 4

    /// The number of players the next level allows (`svs.maxclients`); 1 is a single-player game.
    var maximumClients = 1

    /// The most players `maxplayers` can set (`svs.maxclientslimit`).
    var clientLimit = defaultClientLimit

    /// A Boolean value that indicates whether the server takes players over the network (`listening`).
    var isListening = false

    /// The UDP port the server listens on (`net_hostport`).
    var port = NetworkAddress.defaultPort
}

extension LocalGame {
    // MARK: The client's connection

    /// Returns `true` if the client's connection can take another reliable message (`NET_CanSendMessage`).
    ///
    /// - Returns: `true` if a reliable message can be sent now; otherwise, `false`, including when there is no
    ///   connection.
    mutating func canSendReliable() -> Bool {
        switch connection {
        case .loopback: return network.loopback?.canSendReliable(from: .client) ?? false
        case .remote(var remote):
            defer { connection = .remote(remote) }
            return remote.canSendReliable(at: realTime)
        case nil: return false
        }
    }

    /// Sends a reliable message on the client's connection (`NET_SendMessage`).
    ///
    /// - Parameter message: The message's bytes.
    /// - Throws: `ChannelError.closed` when there is no connection, or the channel's error when the message
    ///   can't be sent.
    mutating func sendReliable(_ message: [UInt8]) throws {
        switch connection {
        case .loopback: try network.loopback?.sendReliable(message, from: .client)
        case .remote(var remote):
            defer { connection = .remote(remote) }
            try remote.sendReliable(message, at: realTime)
        case nil: throw ChannelError.closed
        }
    }

    /// Sends an unreliable message on the client's connection (`NET_SendUnreliableMessage`).
    ///
    /// The message is dropped when there is no connection or the network can't send it.
    ///
    /// - Parameter message: The message's bytes.
    mutating func sendUnreliable(_ message: [UInt8]) {
        switch connection {
        case .loopback: network.loopback?.sendUnreliable(message, from: .client)
        case .remote(var remote):
            try? remote.sendUnreliable(message)
            connection = .remote(remote)
        case nil: break
        }
    }

    /// Receives the next message from the client's connection (`NET_GetMessage`).
    ///
    /// A message from the local server is also added to `serverDatagrams` while that is recording, for the wire
    /// golden. A message from a server over the network never is.
    ///
    /// - Returns: The message, `.idle` when nothing has arrived, or `.closed` when there is no connection or
    ///   it has ended.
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

    /// Closes the connection and shuts down a server running here, as `CL_Disconnect` does.
    ///
    /// A server over the network is sent `clc_disconnect` first. A demo that is playing stops, and a join
    /// that is still waiting for its answer is cancelled.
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

    /// Shuts the server down, as `Host_ShutdownServer` does.
    ///
    /// The players over the network are told and dropped, and the loopback closes. A listening server keeps
    /// listening for the next level.
    mutating func shutDownServer() {
        guard var server else { return }
        try? server.shutDown(network: &network)
        consoleOutput += server.takeConsoleOutput()
        self.server = nil
        network.loopback = nil
        if connection == .loopback { connection = nil }
    }

    /// Starts joining a server at a network address: the old game ends and the join request goes out
    /// (`CL_Connect_f`).
    ///
    /// The connection completes later, in ``pollConnector()``.
    ///
    /// ```swift
    /// let output = game.connect(to: "192.168.1.20:26000")  // "trying...\n"
    /// ```
    ///
    /// - Parameter text: The server's address, optionally followed by a port. The port defaults to
    ///   ``MultiplayerSettings/port``.
    /// - Returns: `trying...` when the request went out; otherwise, an error message, or an empty string when
    ///   the address couldn't be resolved.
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

    /// Runs one pass of `_Datagram_Connect`'s wait, once a frame until the server answers.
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

    /// Handles `listen`: whether the server takes players over the network.
    ///
    /// - Parameter command: The `listen` command, whose optional argument is 0 or 1.
    /// - Returns: The current setting when there is no argument; otherwise, what opening or closing the port
    ///   prints.
    mutating func setListening(_ command: ConsoleCommand) -> String {
        guard let argument = command.arguments.first else {
            return "\"listen\" is \"\(network.isListening ? 1 : 0)\"\n"
        }
        multiplayer.isListening = QuakeNumber.leadingInteger(of: argument) != 0
        return applyListening()
    }

    /// Opens or closes the server's control port to match `multiplayer.isListening`.
    ///
    /// Nothing happens if the port is already open on the right number. If the network can't listen,
    /// `isListening` is turned off.
    ///
    /// - Returns: The addresses the server listens on when the port opens; an error message when it can't;
    ///   otherwise, an empty string.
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

    /// Handles `maxplayers`: sets how many players the next level allows (`MaxPlayers_f`).
    ///
    /// A value above ``MultiplayerSettings/clientLimit`` is lowered to it. More than one player turns on
    /// listening and `deathmatch`; one turns `deathmatch` off. It can't change while a server is running.
    ///
    /// - Parameters:
    ///   - command: The `maxplayers` command, whose optional argument is the player count.
    ///   - variables: The console variables, whose `deathmatch` the command sets.
    /// - Returns: The current count when there is no argument; otherwise, any messages from the change.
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

    /// Handles `port`: sets the port the server listens on (`NET_Port_f`).
    ///
    /// - Parameter command: The `port` command, whose optional argument is a number from 1 to 65534.
    /// - Returns: The current port when there is no argument; an error message for a number out of range;
    ///   otherwise, what reopening the port prints.
    mutating func setPort(_ command: ConsoleCommand) -> String {
        guard let argument = command.arguments.first else { return "\"port\" is \"\(multiplayer.port)\"\n" }
        let number = QuakeNumber.leadingInteger(of: argument)
        guard (1...65534).contains(number) else { return "Bad value, must be between 1 and 65534\n" }
        multiplayer.port = UInt16(number)
        return applyListening()
    }

    /// Returns the server's host name, address, level and players (`Host_Status_f`).
    ///
    /// - Returns: The status text, or an empty string when no server is running here.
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

    /// The server's `hostname` variable, or `UNNAMED` when it has none.
    private var serverHostName: String { server?.consoleVariables["hostname"] ?? "UNNAMED" }
}
