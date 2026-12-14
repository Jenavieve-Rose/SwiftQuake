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

    /// The console commands that ``run(_:context:)`` takes, which ``register(on:)`` registers with the
    /// interpreter.
    ///
    /// It handles all but `bf` and `v_cshift` itself, and passes those two to the client.
    static let gameCommands = [
        "map", "changelevel", "restart", "save", "load", "disconnect", "maxplayers", "sizeup", "sizedown", "startdemos",
        "playdemo", "timedemo", "stopdemo", "reconnect", "name", "color", "impulse", "centerview", "bf", "v_cshift",
        "connect", "listen", "port", "status",
    ]

    /// Registers the game's commands and the variables the client and server read.
    ///
    /// The commands are ``gameCommands`` and ``forwardedCommands``. The variables are the server's (see
    /// `ServerVariable`) and the client's, which include the Mac renderer's display settings. Variables the
    /// player changes and WinQuake saves are archived to the configuration file.
    ///
    /// ```swift
    /// LocalGame.register(on: &interpreter)
    /// ```
    ///
    /// - Parameter interpreter: The console interpreter to register the commands and variables with.
    static func register(on interpreter: inout CommandInterpreter) {
        for name in gameCommands + forwardedCommands { interpreter.registerCommand(name) }
        for variable in ServerVariable.allCases {
            interpreter.registerVariable(ConsoleVariable(variable.rawValue, defaultValue: variable.defaultValue))
        }
        let clientVariables: [(String, String, Bool)] = [
            ("_cl_name", "player", true), ("_cl_color", "0", true), ("cl_upspeed", "200", false),
            ("cl_forwardspeed", "200", true), ("cl_backspeed", "200", true), ("cl_sidespeed", "350", false),
            ("cl_movespeedkey", "2.0", false), ("cl_yawspeed", "140", false), ("cl_pitchspeed", "150", false),
            ("cl_anglespeedkey", "1.5", false), ("v_centermove", "0.15", false), ("v_centerspeed", "500", false),
            ("fraglimit", "0", false), ("timelimit", "0", false), ("noexit", "0", false),
            ("samelevel", "0", false), ("temp1", "0", false), ("registered", "1", false),
            ("viewsize", "100", true), ("gamma", "1", true), ("m_pitch", "0.022", true), ("m_yaw", "0.022", true),
            ("m_forward", "1", true), ("m_side", "0.8", true), ("lookspring", "0", true), ("lookstrafe", "0", true),
            ("scr_conspeed", "300", false), ("con_notifytime", "3", false),
            ("crosshair", "1", true), ("cl_crossx", "0", false), ("cl_crossy", "0", false),
            // An unbound mouse wheel picks weapons: down the next (impulse 10), up the previous (impulse 12).
            ("cl_wheelweapons", "1", true),
            ("hostname", "UNNAMED", false),
            // vid_win.c: the mode in use (-1 until one is chosen) and the one to start in.
            ("vid_mode", "-1", false), ("_vid_default_mode_win", "\(VideoMode.defaultMode)", true),
            ("vid_integerscale", "0", true), ("vid_fullscreen", "0", false),
            // The Metal renderer's display: fill the window, render rows (0 native, -1 the 2D layer's own),
            // HUD style (0 classic, 1 translucent, 2 modern), HUD scale (0 auto) and the bar's opacity.
            ("vid_fill", "0", true), ("r_resolution", "0", true), ("scr_hudstyle", "0", true),
            ("scr_hudscale", "0", true), ("scr_sbaralpha", "0.75", true),
            // The software renderer's 2D scale: 1 is WinQuake's pixel for pixel, 0 the largest whole number.
            ("sw_hudscale", "1", true),
            // A Mac addition from later engines: the frame rate in the screen's top right corner, 1 on, 0 off.
            ("scr_showfps", "0", true),
            // Draw between host frames on screens faster than 72 Hz (MotionSmoother): 1 on, 0 as WinQuake.
            ("cl_smoothmotion", "1", true),
            // Spatial sound: 1 places each sound in the world around the listener (headphones or speakers),
            // 0 is WinQuake's stereo panning.
            ("snd_spatial", "0", true),
            // The window's drawable in pixels, kept current by the app for the video menu.
            ("vid_width", "0", false), ("vid_height", "0", false),
        ]
        for (name, value, isArchived) in clientVariables {
            interpreter.registerVariable(ConsoleVariable(name, defaultValue: value, isArchived: isArchived))
        }
    }

    /// Runs one console command that the host didn't handle itself.
    ///
    /// Commands in ``forwardedCommands`` go to the server on the player's behalf. The others are the game's
    /// own commands (``gameCommands``): starting and ending levels, saving and loading, demos, networking and
    /// the player's name and colour. Any other command goes to the client.
    ///
    /// ```swift
    /// let output = game.run(ConsoleCommand(name: "map", arguments: ["e1m1"]), context: &context)
    /// ```
    ///
    /// - Parameters:
    ///   - command: The command to run.
    ///   - context: The interpreter's variables, which the command may read and change.
    /// - Returns: The console text the command prints, which is empty for most commands.
    mutating func run(_ command: ConsoleCommand, context: inout CommandContext) -> String {
        let name = command.name.lowercased()
        if Self.forwardedCommands.contains(name) { return forward(command) }
        switch name {
        case "map": return startMap(command, variables: &context.variables)
        case "changelevel": return changeLevel(command, variables: &context.variables)
        case "save": return save(command)
        case "disconnect": disconnect()  // `CL_Disconnect_f`.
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

    /// Handles `connect`: `local` joins the server running here; anything else is a network address (`CL_Connect_f`).
    ///
    /// - Parameters:
    ///   - command: The `connect` command, whose first argument is `local` or an address.
    ///   - variables: The console variables, which supply the player's name and colour.
    /// - Returns: The console text the connection attempt prints, or an empty string.
    private mutating func connect(_ command: ConsoleCommand, variables: ConsoleVariables) -> String {
        guard let address = command.arguments.first else { return "" }
        guard address.lowercased() == "local" else { return connect(to: address) }
        if server != nil { connectLocally(spawnParameters: "", variables: variables) }
        return ""
    }

    /// Sends a command to the server on the player's behalf (`Cmd_ForwardToServer`).
    ///
    /// - Parameter command: The command to send, with its arguments.
    /// - Returns: An error message when the game isn't connected; otherwise, an empty string.
    private mutating func forward(_ command: ConsoleCommand) -> String {
        guard connection != nil else { return "Can't \"\(command.name)\", not connected\n" }
        let arguments = command.arguments.isEmpty ? "\n" : command.arguments.joined(separator: " ")
        client.forwardToServer(command.name + " " + arguments)
        return ""
    }

    /// Handles `map`: ends any game, spawns the level and connects to it (`Host_Map_f`).
    ///
    /// The first argument is the level's name. Any other arguments are passed to the level as spawn
    /// parameters.
    ///
    /// - Parameters:
    ///   - command: The `map` command.
    ///   - variables: The console variables, which the new level may change.
    /// - Returns: The console text the spawn prints, which is empty when the level loads.
    private mutating func startMap(_ command: ConsoleCommand, variables: inout ConsoleVariables) -> String {
        disconnect()  // `CL_Disconnect` and `Host_ShutdownServer`.
        isMenuOpen = false
        let output = spawn(command.arguments.first ?? "", variables: &variables)
        guard server != nil else { return output }
        connectLocally(spawnParameters: command.arguments.dropFirst().map { $0 + " " }.joined(), variables: variables)
        return output
    }

    /// Connects the client to the server running in this process (`CL_EstablishConnection` and
    /// `Host_Reconnect_f`).
    ///
    /// The client takes the player's name and colour from the console variables, and a loopback channel
    /// joins it to the server.
    ///
    /// - Parameters:
    ///   - spawnParameters: The text the player passes to the level, such as the arguments after the level
    ///     name in `map`. It is empty for `connect local`.
    ///   - variables: The console variables that supply `_cl_name` and `_cl_color`.
    mutating func connectLocally(spawnParameters: String, variables: ConsoleVariables) {
        client.connect(to: .localServer)
        client.identity = PlayerIdentity(
            name: variables.value(named: "_cl_name") ?? "player",
            color: Int(Int32(saturating: QuakeNumber.value(of: variables.value(named: "_cl_color") ?? "0"))),
            spawnParameters: spawnParameters)
        network.loopback = LoopbackChannel.connect()
        connection = .loopback
    }

    /// Handles `changelevel`: the player's state is saved and the next level spawns (`Host_Changelevel_f`).
    ///
    /// - Parameters:
    ///   - command: The `changelevel` command, which needs exactly one argument, the level's name.
    ///   - variables: The console variables, which the new level may change.
    /// - Returns: A usage or error message when the command can't run; otherwise, the text the spawn prints.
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

    /// Loads a level and starts a server for it (`SV_SpawnServer`).
    ///
    /// The clients of a running level are told to reconnect, then the level loads, carrying over what the
    /// previous server saved for the player. The rest of this frame runs with a frame time of 0.1 seconds.
    /// If the level can't load, the game stops with an error and ``server`` is `nil`.
    ///
    /// ```swift
    /// let output = spawn("e1m1", variables: &context.variables)
    /// ```
    ///
    /// - Parameters:
    ///   - level: The level's name, such as `e1m1`.
    ///   - variables: The console variables the server reads, which it may change.
    /// - Returns: An empty string. Errors go through `fail(_:)`.
    mutating func spawn(_ level: String, variables: inout ConsoleVariables) -> String {
        if let server {  // `SV_SendReconnect`.
            server.sendReconnect(network: &network)
            if connection == .loopback { client.reconnect() }
        }
        let previous = server
        server = nil
        client.reset()  // `Host_ClearMemory`.
        do {
            let map = try assets.map(named: level)
            var next = try GameServer(
                level: level, map: map, program: program, resources: assets,
                consoleVariables: variables.assignments, random: client.random,
                maximumClients: multiplayer.maximumClients, previous: previous,
                missionPack: assets.files.missionPack)
            next.recordsPlayerTouches = recordsPlayerTouches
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

    /// Handles `name`: the name is kept and, when connected, sent to the server (`Host_Name_f`).
    ///
    /// A name is at most 15 bytes. With no argument the command prints the current name.
    ///
    /// - Parameters:
    ///   - command: The `name` command.
    ///   - variables: The console variables, which hold `_cl_name`.
    /// - Returns: The current name when there is no argument; otherwise, an empty string, or whatever
    ///   forwarding the command prints.
    private mutating func setName(_ command: ConsoleCommand, variables: inout ConsoleVariables) -> String {
        let current = variables.value(named: "_cl_name") ?? ""
        guard !command.arguments.isEmpty else { return "\"name\" is \"\(current)\"\n" }
        let name = String(command.arguments.joined(separator: " ").utf8.prefix(15)) ?? ""
        guard name != current else { return "" }
        variables.set("_cl_name", to: name)
        client.identity.name = name
        return connection == nil ? "" : forward(command)
    }

    /// Handles `color`: the shirt and trouser colours are kept and, when connected, sent to the server
    /// (`Host_Color_f`).
    ///
    /// The first argument is the shirt colour and the optional second is the trousers, each 0 to 13. One
    /// argument sets both. With no argument the command prints the current colours.
    ///
    /// - Parameters:
    ///   - command: The `color` command.
    ///   - variables: The console variables, which hold `_cl_color`.
    /// - Returns: The current colours and a usage line when there is no argument; otherwise, an empty string,
    ///   or whatever forwarding the command prints.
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
