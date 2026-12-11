// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake host_cmd.c (Host_Map_f, Host_Changelevel_f, Host_Restart_f,
// Host_Reconnect_f, Host_Name_f, Host_Color_f), sv_main.c (SV_SpawnServer, SV_SendReconnect),
// cmd.c (Cmd_ForwardToServer), cl_input.c (IN_Impulse) and view.c (V_StartPitchDrift).
import Foundation
import QuakeAssets
import QuakeClient
import QuakeCommands
import QuakeFoundation
import QuakeNetworking
import QuakeServer
import QuakeVM

extension LocalGame {
    /// Commands the server runs for the player when the console forwards them.
    static let forwardedCommands = ["kill", "god", "notarget", "noclip", "fly", "pause", "say", "say_team", "give"]
    static let gameCommands = [
        "map", "changelevel", "restart", "save", "load", "disconnect", "maxplayers", "sizeup", "sizedown", "startdemos",
        "playdemo", "timedemo", "stopdemo", "reconnect", "name", "color", "impulse", "centerview", "bf", "v_cshift",
        "connect", "listen", "port", "status", "game",
    ]

    /// Registers the game's commands and the variables the client and server read.
    static func register(on interpreter: inout CommandInterpreter) {
        for name in gameCommands + forwardedCommands { interpreter.registerCommand(name) }
        for variable in HostVariables.registrationOrder { interpreter.registerVariable(variable) }
    }

    mutating func run(_ command: ConsoleCommand, context: inout CommandContext) -> String {
        let name = command.name.lowercased()
        if Self.forwardedCommands.contains(name) { return forward(command) }
        switch name {
        case "map": return startMap(command, variables: &context.variables)
        case "changelevel": return changeLevel(command, variables: &context.variables)
        case "save": return save(command)
        case "disconnect": disconnect()  // `CL_Disconnect_f`.
        case "game": return switchGame(command, variables: context.variables)
        case "maxplayers": return setMaximumPlayers(command, variables: &context.variables)
        case "listen": return setListening(command)
        case "port": return setPort(command)
        case "connect": return connect(command, variables: context.variables)
        case "status":
            guard server != nil else { return forward(command) }
            return status()
        case "sizeup", "sizedown":  // SCR_SizeUp_f and SCR_SizeDown_f.
            let size = QuakeNumber.value(of: context.variables.value(named: "viewsize") ?? "100")
            let step: Float = command.name.lowercased() == "sizeup" ? 10 : -10
            _ = context.variables.set("viewsize", to: String(format: "%g", Double(min(max(size + step, 30), 120))))
        case "startdemos": break  // The start-up demo loop is not played; the main menu opens instead.
        case "playdemo": return playDemo(command)
        case "timedemo": return playDemo(command, isTimedemo: true)
        case "stopdemo": stopDemo()
        case "load": return load(command, variables: &context.variables)
        case "restart":
            guard let level = server?.levelName else { return "" }
            return spawn(level, variables: &context.variables)
        case "reconnect": client.reconnect()
        case "name": return setName(command, variables: &context.variables)
        case "color": return setColor(command, variables: &context.variables)
        case "impulse":
            impulse = UInt8(truncatingIfNeeded: QuakeNumber.leadingInteger(of: command.arguments.first ?? ""))
        case "centerview": client.startPitchDrift(settings: MoveSettings(context.variables))
        default: client.runConsoleCommand(command.words)
        }
        return ""
    }

    /// `CL_Connect_f`: `local` joins the server running here; anything else is a network address.
    private mutating func connect(_ command: ConsoleCommand, variables: ConsoleVariables) -> String {
        guard let address = command.arguments.first else { return "" }
        guard address.lowercased() == "local" else { return connect(to: address) }
        if server != nil { connectLocally(spawnParameters: "", variables: variables) }
        return ""
    }

    /// `Cmd_ForwardToServer`.
    private mutating func forward(_ command: ConsoleCommand) -> String {
        guard connection != nil else { return "Can't \"\(command.name)\", not connected\n" }
        let arguments = command.arguments.isEmpty ? "\n" : command.arguments.joined(separator: " ")
        client.forwardToServer(command.name + " " + arguments)
        return ""
    }

    /// `Host_Map_f`: ends any game, spawns the level and connects to it.
    private mutating func startMap(_ command: ConsoleCommand, variables: inout ConsoleVariables) -> String {
        disconnect()  // `CL_Disconnect` and `Host_ShutdownServer`.
        isMenuOpen = false
        let output = spawn(command.arguments.first ?? "", variables: &variables)
        guard server != nil else { return output }
        connectLocally(spawnParameters: command.arguments.dropFirst().map { $0 + " " }.joined(), variables: variables)
        return output
    }

    /// `connect local`: `CL_EstablishConnection` and `Host_Reconnect_f`.
    mutating func connectLocally(spawnParameters: String, variables: ConsoleVariables) {
        client.connect(to: .localServer)
        client.identity = PlayerIdentity(
            name: variables.value(named: "_cl_name") ?? "player",
            color: Int(Int32(saturating: QuakeNumber.value(of: variables.value(named: "_cl_color") ?? "0"))),
            spawnParameters: spawnParameters)
        network.loopback = LoopbackChannel.connect()
        connection = .loopback
    }

    /// `Host_Changelevel_f`: the player's state is saved and the next level spawns.
    private mutating func changeLevel(_ command: ConsoleCommand, variables: inout ConsoleVariables) -> String {
        guard command.arguments.count == 1 else {
            return "changelevel <levelname> : continue game on a new level\n"
        }
        guard server != nil else { return "Only the server may changelevel\n" }
        do {
            try server?.saveSpawnParameters()
        } catch {
            fail(error.description)
            return ""
        }
        return spawn(command.arguments[0], variables: &variables)
    }

    /// `SV_SpawnServer`: clients of a running level are told to reconnect, the level loads, and
    /// the rest of this frame runs with a frame time of 0.1 seconds.
    mutating func spawn(_ level: String, variables: inout ConsoleVariables) -> String {
        if let server {  // `SV_SendReconnect`.
            server.sendReconnect(network: &network)
            if connection == .loopback { client.reconnect() }
        }
        let previous = server
        server = nil
        client.reset()  // `Host_ClearMemory`.
        do {
            let profile = try profile(for: level)
            let map = try assets.map(named: level, profile: profile)
            var next = try GameServer(
                level: level, map: map, program: program.adapted(to: profile), resources: assets,
                consoleVariables: variables.assignments, random: client.random,
                maximumClients: multiplayer.maximumClients, previous: previous,
                missionPack: assets.files.missionPack, profile: profile)
            next.recordsPlayerTouches = recordsPlayerTouches
            client.levelProfile = profile
            client.random = next.random
            Self.copy(next.consoleVariables, into: &variables)
            consoleOutput += next.takeConsoleOutput()
            server = next
        } catch {
            if var previous { try? previous.shutDown(network: &network) }
            fail("SV_SpawnServer \(level): \(error)")
            return ""
        }
        frameTimeOverride = 0.1
        return ""
    }

    /// The profile `level` loads with: the forced one, or the one its content needs. Choosing extended is logged
    /// with its reasons; classic, the choice for every retail level, prints nothing, as WinQuake does.
    private mutating func profile(for level: String) throws -> EngineProfile {
        if let forcedProfile { return forcedProfile }
        let selection = ProfileSelection.select(
            level: level, mapData: try assets.files.file("maps/\(level).bsp").contents, program: program,
            resources: assets)
        if selection.profile == .extended {
            consoleOutput +=
                "Extended profile for \(level): "
                + selection.reasons.map(\.description).joined(separator: "; ") + "\n"
        }
        return selection.profile
    }

    /// `Host_Name_f` from the console: the name is kept and, when connected, sent to the server.
    private mutating func setName(_ command: ConsoleCommand, variables: inout ConsoleVariables) -> String {
        let current = variables.value(named: "_cl_name") ?? ""
        guard !command.arguments.isEmpty else { return "\"name\" is \"\(current)\"\n" }
        let name = String(command.arguments.joined(separator: " ").utf8.prefix(15)) ?? ""
        guard name != current else { return "" }
        variables.set("_cl_name", to: name)
        client.identity.name = name
        return connection == nil ? "" : forward(command)
    }

    /// `Host_Color_f` from the console.
    private mutating func setColor(_ command: ConsoleCommand, variables: inout ConsoleVariables) -> String {
        let arguments = command.arguments
        guard let first = arguments.first else {
            let color = Int32(saturating: QuakeNumber.value(of: variables.value(named: "_cl_color") ?? "0"))
            return "\"color\" is \"\(color >> 4) \(color & 15)\"\ncolor <0-13> [0-13]\n"
        }
        let top = min(Int(QuakeNumber.leadingInteger(of: first)) & 15, 13)
        let bottom = min(Int(QuakeNumber.leadingInteger(of: arguments.count > 1 ? arguments[1] : first)) & 15, 13)
        variables.set("_cl_color", to: String(format: "%f", Double(top * 16 + bottom)))
        client.identity.color = top * 16 + bottom
        return connection == nil ? "" : forward(command)
    }
}
