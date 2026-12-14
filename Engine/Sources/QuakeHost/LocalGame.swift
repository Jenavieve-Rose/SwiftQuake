// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake host.c (_Host_Frame, Host_ServerFrame), cl_main.c (CL_SendCmd,
// CL_ReadFromServer, CL_GetMessage), screen.c (SCR_UpdateScreen) and the cvars of cl_main.c,
// cl_input.c, view.c and host_cmd.c.
import QuakeAssets
import QuakeClient
import QuakeCommands
import QuakeFoundation
import QuakeNetworking
import QuakeServer
import QuakeVM

/// The game's side of a host frame: the client, the server it plays on and the connection between them.
///
/// `GameSession` owns one. ``GameHost`` runs a frame as a series of ``HostStage`` values and calls
/// ``perform(_:controls:)`` for each; this type does the stages that belong to the game. Its console
/// commands (`map`, `save`, `connect`, `game` and the rest) live in the `LocalGame+` extensions. The client
/// always plays through a ``ClientConnection``: a loopback channel to the local `GameServer` for single
/// player, or a network connection to a remote one. The server is `nil` when the client plays a remote
/// server, a demo or nothing at all.
///
/// Each level started here runs under an `EngineProfile`: the one ``ProfileSelection`` finds its content
/// needs, or ``forcedProfile`` when that is set. The server and the client are both told which.
///
/// The stages the game does work in, in the order a frame runs them (WinQuake's `_Host_Frame`):
///
/// - ``HostStage/input``: Notes whether a menu or the console has the keyboard and takes the frame's clock.
/// - ``HostStage/networkPoll``: Answers a pending join request (`pollConnector()`).
/// - ``HostStage/sendClientCommand``: Sends the player's move and any reliable text (`CL_SendCmd`).
/// - ``HostStage/server``: Runs the server for the frame's time (`Host_ServerFrame`).
/// - ``HostStage/readServer``: Parses what the server sent and advances the client (`CL_ReadFromServer`).
/// - ``HostStage/screen``: Builds the frame the renderer draws (`SCR_UpdateScreen`).
///
/// ```swift
/// var game = LocalGame(assets: assets, program: program, transport: nil)
/// var controls = HostControls(buttons: buttons, variables: variables, frameDuration: 1.0 / 72)
/// for stage in HostStage.allCases { game.perform(stage, controls: &controls) }
/// ```
struct LocalGame: HostFrameRunner, Sendable {
    /// The game's files: the pak contents, palette and everything else loaded from disk.
    let assets: GameAssets

    /// The compiled QuakeC game logic (`progs.dat`) that every server this game starts runs.
    ///
    /// It is kept as the file has it. Each server gets it adapted to its level's profile
    /// (`QuakeProgram.adapted(to:)`), which adds vkQuake's engine fields under the extended profile.
    let program: QuakeProgram

    /// The client: what it has learned from the server, and the moves and view it produces.
    var client: GameClient

    /// The local server, or `nil` while there is none (no level is running, or the client plays a remote
    /// server or a demo).
    var server: GameServer?

    /// The server's connections: the loopback channel to this client and any network players.
    var network = ServerNetwork()
    /// The client's connection, present while it is connected (`cls.state == ca_connected`).
    var connection: ClientConnection?
    /// A request to join a server over the network, while it is answered.
    var connector: DatagramConnector?
    /// Which video menu Options opens, as the app's renderer asks.
    var videoMenu = VideoMenuKind.software
    /// Opens UDP sockets; `nil` when networking is off (`-nolan`), leaving only the loopback.
    var transport: (any DatagramNetwork)?
    /// Network settings: `maxplayers`, `listen` and `port`.
    var multiplayer = MultiplayerSettings()
    /// `realtime` as of this frame, the clock network connections run on.
    var realTime = 0.0
    /// `in_impulse`, sent with the next move.
    var impulse: UInt8 = 0
    /// A Boolean value that indicates whether mouse look was held last frame (for `lookspring`).
    var wasMouseLooking = false
    /// `host_frametime` when a level spawned this frame: `SV_SpawnServer` sets it to 0.1.
    var frameTimeOverride: Double?
    /// A Boolean value that indicates whether a menu or the console had the keyboard this frame.
    ///
    /// ``HostStage/input`` sets it from the key destination. In a single-player game the server doesn't run
    /// the world while it is `true`.
    var isMenuOpen = false

    /// A Boolean value that indicates whether servers this game starts record which entities the first
    /// player touches.
    ///
    /// Scripted play sets it; it is copied to each new server. See `GameServer.recordsPlayerTouches`.
    var recordsPlayerTouches = false

    /// The profile every level this game starts loads with, or `nil` to let ``ProfileSelection`` choose for
    /// each level.
    ///
    /// The comparisons with the vkQuake oracle set it to `.extended`, so that a level whose content needs
    /// only the classic profile still runs as vkQuake does.
    var forcedProfile: EngineProfile?

    /// The messages this client has received from the local server, oldest first, or `nil` when they aren't
    /// being recorded.
    ///
    /// Only messages on the loopback connection are added. Recording is for the wire golden, the test that
    /// pins every message the server sends; while this is `nil` it costs nothing.
    /// ``GameSession/recordsServerDatagrams`` turns it on and ``GameSession/takeServerDatagrams()`` empties
    /// it.
    var serverDatagrams: [ChannelMessage]?

    /// The newest frame ``HostStage/screen`` built for the renderer, or `nil` before the first one and
    /// whenever the client has nothing to show.
    var latestRenderFrame: RenderFrame?

    /// The demo being played in the game (`cls.demoplayback`), or nil.
    var demo: DemoPlayer?
    /// The frames and wall time of a `timedemo` (`cls.timedemo`, `td_startframe`, `td_starttime`), or nil.
    var timedemo: TimedemoCount?
    /// The message of the most recent host error (`Host_Error`), or `nil` if none has happened.
    var lastError: String?

    /// Console text the game has produced that the host hasn't printed yet, such as server prints and host
    /// errors.
    var consoleOutput = ""

    /// Where `save` writes and `load` reads; without one, saving reports it cannot open the file.
    var saves: SaveDirectory?

    /// The game folders the `game` command asked to switch to, or `nil` when no switch is wanted.
    ///
    /// The folders are in the order they stack on `id1`, oldest first; an empty array asks for `id1` alone.
    /// ``switchGame(_:variables:)`` sets it. The app then does the switch itself, as vkQuake's
    /// `COM_SwitchGame` does, by opening the new folders.
    var requestedGames: [String]?

    /// Creates a game with no level running and a client that plays through the local server.
    ///
    /// - Parameters:
    ///   - assets: The game's files.
    ///   - program: The compiled QuakeC game logic.
    ///   - transport: Opens the UDP sockets for network play, or `nil` to turn networking off (`-nolan`),
    ///     which leaves only the loopback connection.
    init(assets: GameAssets, program: QuakeProgram, transport: (any DatagramNetwork)? = UDPTransport()) {
        self.assets = assets
        self.program = program
        self.transport = transport
        client = GameClient(assets: assets, source: .localServer)
    }

    /// The stage order.
    ///
    /// A client of a server over the network sends its move after the console runs; otherwise the host runs
    /// every stage, which does nothing while it has no server.
    var hostRole: HostRole {
        guard server == nil, connector != nil || (connection != nil && connection != .loopback) else {
            return HostRole()
        }
        return HostRole(runsLocalServer: false, isConnected: true)
    }

    /// What the menus and console need to know of the game.
    var menuContext: MenuContext {
        MenuContext(
            isConnected: connection != nil, isServerActive: server != nil,
            canSave: server != nil && !client.isAtIntermission, saves: saves, isConsoleForcedUp: !client.isSignedOn,
            videoMenu: videoMenu)
    }

    // MARK: Stages

    /// Runs one stage of the host frame.
    ///
    /// Stages the game has no work for do nothing. Stages that need a connection do nothing until there is
    /// one.
    ///
    /// - Parameters:
    ///   - stage: The stage to run.
    ///   - controls: The frame's input and timing, which the stage may read and change (for example by
    ///     queueing console text).
    mutating func perform(_ stage: HostStage, controls: inout HostControls) {
        switch stage {
        case .input:
            // Single player stops while the keys go to a menu or the console (Host_ServerFrame).
            isMenuOpen = controls.keyDestination != .game
            client.isConsoleOpen = controls.keyDestination == .console
            frameTimeOverride = nil
            realTime = controls.realTime
            network.time = realTime
            // rand() at the top of `_Host_Frame`; a demo's frame draws it as it starts (DemoPlayer).
            if demo == nil { client.startFrame() }
        case .networkPoll: pollConnector()
        case .sendClientCommand: sendCommand(controls: &controls)
        case .server: runServer(controls: &controls)
        case .readServer:
            if demo != nil { readDemo(controls: &controls) } else { readServer(controls: &controls) }
        case .screen: updateScreen(controls: controls)
        default: break
        }
    }

    /// Returns the time the client and server advance by this frame.
    ///
    /// - Parameter controls: The frame's input and timing.
    /// - Returns: `frameTimeOverride` when a level spawned this frame, otherwise the frame's own duration,
    ///   in seconds.
    private func frameTime(_ controls: HostControls) -> Double {
        frameTimeOverride ?? controls.frameDuration
    }

    /// Sends the player's move once signed on, then any reliable text the far end is ready for (`CL_SendCmd`).
    ///
    /// - Parameter controls: The frame's input, whose buttons and mouse motion the move is built from.
    private mutating func sendCommand(controls: inout HostControls) {
        guard connection != nil else { return }
        if client.isSignedOn {
            let settings = MoveSettings(controls.variables)
            // IN_MLookUp: letting go of mouse look recentres the view when `lookspring` is on.
            let isLooking = controls.buttons.isHeld(.mouseLook)
            if wasMouseLooking, !isLooking,
                QuakeNumber.value(of: controls.variables.value(named: "lookspring") ?? "0") != 0
            {
                client.startPitchDrift(settings: settings)
            }
            wasMouseLooking = isLooking
            let move = client.makeMove(
                controls: &controls.buttons, settings: settings, impulse: impulse,
                frameTime: frameTime(controls), mouse: SIMD2<Float>(controls.pointerMotion))
            impulse = 0
            if let move { sendUnreliable(move) }
        }
        guard !client.pendingMessage.isEmpty, canSendReliable() else { return }
        do {
            try sendReliable(client.pendingMessage)
        } catch {
            return fail("CL_WriteToServer: lost server connection")
        }
        client.clearPendingMessage()
    }

    /// Runs the server for one frame, lending it the client's random generator (`Host_ServerFrame`).
    ///
    /// Text the level queues for the host goes to `controls`, and the console variables the level changed
    /// are copied back. A server error ends the game through ``fail(_:)``.
    ///
    /// - Parameter controls: The frame's timing and console variables, and the queue for host commands.
    private mutating func runServer(controls: inout HostControls) {
        guard var server else { return }
        server.updateConsoleVariables(controls.variables.assignments)
        server.random = client.random
        do {
            try server.runFrame(frameTime: frameTime(controls), network: &network, runsWorld: runsWorld)
        } catch {
            return fail(error.description)
        }
        client.random = server.random
        controls.queuedText += server.takeHostCommands()
        consoleOutput += server.takeConsoleOutput()
        Self.copy(server.consoleVariables, into: &controls.variables)
        self.server = server
    }

    /// A Boolean value that indicates whether the server runs the world this frame.
    ///
    /// Single player stops while the keys go to a menu or the console; a game with other players does not
    /// (`Host_ServerFrame` with `svs.maxclients > 1`).
    private var runsWorld: Bool { !isMenuOpen || (server?.maximumClients ?? 1) > 1 }

    /// Advances the client's clock and parses every waiting message (`CL_ReadFromServer`).
    ///
    /// Text the server stuffed into the client goes to the command buffer. A lost connection or a message
    /// that fails to parse ends the game through ``fail(_:)``; a server that disconnects ends it with
    /// `Host_EndGame`.
    ///
    /// - Parameter controls: The frame's timing and the queue for stuffed text.
    private mutating func readServer(controls: inout HostControls) {
        guard connection != nil else { return }
        client.advanceTime(by: frameTime(controls))
        while true {
            let message: ChannelMessage
            switch receive() {
            case .idle:
                controls.queuedText += client.takeStuffedText()
                return
            case .closed: return fail("CL_ReadFromServer: lost server connection")
            case .message(let received): message = received
            }
            // `CL_GetMessage` skips a lone `svc_nop`, the keepalive.
            if message.bytes == [ServerCommand.nop.rawValue] { continue }
            do {
                try client.receive(message.bytes)
            } catch {
                return fail("CL_ParseServerMessage: \(error)")
            }
            if client.isDisconnected {
                // `Host_EndGame`.
                consoleOutput += "Host_EndGame: Server disconnected\n"
                return disconnect()
            }
        }
    }

    /// Relinks the entities and places the view, with its pitch drift, into ``latestRenderFrame``
    /// (`SCR_UpdateScreen`).
    ///
    /// - Parameter controls: The frame's timing and the console variables that set the pitch drift.
    private mutating func updateScreen(controls: HostControls) {
        guard connection != nil else { return }
        do {
            latestRenderFrame = try client.makeFrame(
                delta: frameTime(controls), pitchDrift: MoveSettings(controls.variables))
        } catch {
            fail("SCR_UpdateScreen: \(error)")
        }
    }

    /// Stops the game, shuts the server down and tells the console why (`Host_Error`).
    ///
    /// - Parameter message: The error text, which is kept in ``lastError`` and printed after `Host_Error: `.
    mutating func fail(_ message: String) {
        lastError = message
        consoleOutput += "Host_Error: \(message)\n"
        disconnect()
    }

    /// Copies the values the level changed back to the console's variables of the same name.
    ///
    /// Only variables whose value differs are set, so unchanged ones don't trigger their change handling.
    ///
    /// - Parameters:
    ///   - assignments: The server's console variables, by name.
    ///   - variables: The console's variables, which receive any value that differs.
    static func copy(_ assignments: [String: String], into variables: inout ConsoleVariables) {
        for (name, value) in assignments where variables.value(named: name).map({ $0 != value }) == true {
            variables.set(name, to: value)
        }
    }
}

extension MoveSettings {
    /// Creates settings from the `cl_`, `v_` and mouse variables as the console holds them.
    ///
    /// A variable the console doesn't have keeps the default of `MoveSettings`.
    ///
    /// - Parameter variables: The console's variables.
    init(_ variables: ConsoleVariables) {
        func number(_ name: String, _ fallback: Float) -> Float {
            variables.value(named: name).map(QuakeNumber.value(of:)) ?? fallback
        }
        self.init()
        forwardSpeed = number("cl_forwardspeed", forwardSpeed)
        backSpeed = number("cl_backspeed", backSpeed)
        sideSpeed = number("cl_sidespeed", sideSpeed)
        upSpeed = number("cl_upspeed", upSpeed)
        moveSpeedKey = number("cl_movespeedkey", moveSpeedKey)
        yawSpeed = number("cl_yawspeed", yawSpeed)
        pitchSpeed = number("cl_pitchspeed", pitchSpeed)
        angleSpeedKey = number("cl_anglespeedkey", angleSpeedKey)
        centerMove = number("v_centermove", centerMove)
        centerSpeed = number("v_centerspeed", centerSpeed)
        sensitivity = number("sensitivity", sensitivity)
        mouseYaw = number("m_yaw", mouseYaw)
        mousePitch = number("m_pitch", mousePitch)
        mouseForward = number("m_forward", mouseForward)
        mouseSide = number("m_side", mouseSide)
        looksStrafe = number("lookstrafe", 0) != 0
    }
}
