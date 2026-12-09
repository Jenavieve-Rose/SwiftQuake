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

/// The work of a host frame that belongs to the game: its commands, the client's move, the
/// server frame and the client reading the server.
struct LocalGame: HostFrameRunner, Sendable {
    let assets: GameAssets
    let program: QuakeProgram
    var client: GameClient
    var server: GameServer?
    /// The loopback connection, present while the client is connected (`cls.state == ca_connected`).
    var channel: LoopbackChannel?
    /// `in_impulse`, sent with the next move.
    var impulse: UInt8 = 0
    /// Mouse look was held last frame (for `lookspring`).
    var wasMouseLooking = false
    /// `host_frametime` when a level spawned this frame: `SV_SpawnServer` sets it to 0.1.
    var frameTimeOverride: Double?
    var isMenuOpen = false
    var recordsPlayerTouches = false
    var latestRenderFrame: RenderFrame?
    var lastError: String?
    var consoleOutput = ""
    /// Where `save` writes and `load` reads; without one, saving reports it cannot open the file.
    var saves: SaveDirectory?

    init(assets: GameAssets, program: QuakeProgram) {
        self.assets = assets
        self.program = program
        client = GameClient(assets: assets, source: .localServer)
    }

    /// What the menus and console need to know of the game.
    var menuContext: MenuContext {
        MenuContext(
            isConnected: channel != nil, isServerActive: server != nil,
            canSave: server != nil && !client.isAtIntermission, saves: saves, isConsoleForcedUp: !client.isSignedOn)
    }

    // MARK: Stages

    mutating func perform(_ stage: HostStage, controls: inout HostControls) {
        switch stage {
        case .input:
            // Single player stops while the keys go to a menu or the console (Host_ServerFrame).
            isMenuOpen = controls.keyDestination != .game
            client.isConsoleOpen = controls.keyDestination == .console
            frameTimeOverride = nil
            client.startFrame()  // rand() at the top of `_Host_Frame`.
        case .sendClientCommand: sendCommand(controls: &controls)
        case .server: runServer(controls: &controls)
        case .readServer: readServer(controls: &controls)
        case .screen: updateScreen(controls: controls)
        default: break
        }
    }

    private func frameTime(_ controls: HostControls) -> Double {
        frameTimeOverride ?? controls.frameDuration
    }

    /// `CL_SendCmd`: the move once signed on, then any reliable text the far end is ready for.
    private mutating func sendCommand(controls: inout HostControls) {
        guard var channel else { return }
        defer { self.channel = channel }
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
            if let move { channel.sendUnreliable(move, from: .client) }
        }
        guard !client.pendingMessage.isEmpty, channel.canSendReliable(from: .client) else { return }
        do {
            try channel.sendReliable(client.pendingMessage, from: .client)
        } catch {
            return fail("CL_SendCmd: message overflow")
        }
        client.clearPendingMessage()
    }

    /// `Host_ServerFrame`, with the shared random generator lent to the server.
    private mutating func runServer(controls: inout HostControls) {
        guard var server, var channel else { return }
        server.updateConsoleVariables(controls.variables.assignments)
        server.random = client.random
        do {
            try server.runFrame(frameTime: frameTime(controls), channel: &channel, runsWorld: !isMenuOpen)
        } catch {
            return fail(error.description)
        }
        client.random = server.random
        controls.queuedText += server.takeHostCommands()
        consoleOutput += server.takeConsoleOutput()
        Self.copy(server.consoleVariables, into: &controls.variables)
        self.server = server
        self.channel = channel
    }

    /// `CL_ReadFromServer`: the client clock advances and every waiting message is parsed; text
    /// the server stuffed into the client goes to the command buffer.
    private mutating func readServer(controls: inout HostControls) {
        guard var channel else { return }
        client.advanceTime(by: frameTime(controls))
        while let message = channel.receive(at: .client) {
            // `CL_GetMessage` skips a lone `svc_nop`, the keepalive.
            if message.bytes == [ServerCommand.nop.rawValue] { continue }
            do {
                try client.receive(message.bytes)
            } catch {
                self.channel = channel
                return fail("CL_ParseServerMessage: \(error)")
            }
        }
        self.channel = channel
        controls.queuedText += client.takeStuffedText()
    }

    /// `SCR_UpdateScreen`: entities are relinked and the view, with its pitch drift, is placed.
    private mutating func updateScreen(controls: HostControls) {
        guard channel != nil else { return }
        do {
            latestRenderFrame = try client.makeFrame(
                delta: frameTime(controls), pitchDrift: MoveSettings(controls.variables))
        } catch {
            fail("SCR_UpdateScreen: \(error)")
        }
    }

    /// `Host_Error` in a local game: the level stops and the console says why.
    mutating func fail(_ message: String) {
        lastError = message
        consoleOutput += "Host_Error: \(message)\n"
        server = nil
        channel = nil
        client.connect()
    }

    /// Copies the values the level changed back to the console's variables of the same name.
    static func copy(_ assignments: [String: String], into variables: inout ConsoleVariables) {
        for (name, value) in assignments where variables.value(named: name).map({ $0 != value }) == true {
            variables.set(name, to: value)
        }
    }
}

extension MoveSettings {
    /// The `cl_` and `v_` variables as the console holds them.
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
