// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake cl_input.c (CL_AdjustAngles, CL_BaseMove, CL_SendMove),
// cl_main.c (CL_SignonReply, CL_SendCmd), cmd.c (Cmd_ForwardToServer) and view.c (V_DriftPitch,
// V_StartPitchDrift, V_StopPitchDrift) and in_win.c (IN_MouseMove). `host_frametime` is a double.
import QuakeCommands
import QuakeFoundation

extension GameClient {
    // MARK: Messages to the server

    /// The reliable message waiting to go to the server (`cls.message`).
    public var pendingMessage: [UInt8] { outgoing.bytes }

    /// Forgets the reliable message once it has been sent.
    public mutating func clearPendingMessage() {
        outgoing.clear()
    }

    /// Queues console text for the server to run (`Cmd_ForwardToServer`).
    ///
    /// - Parameter text: The command text, sent as a `clc_stringcmd`.
    public mutating func forwardToServer(_ text: String) {
        outgoing.write(ClientCommand.stringCommand.rawValue)
        outgoing.writeString(bytes: NetworkMessage.bytes(of: text) ?? Array(text.utf8))
    }

    /// Sends the server the client's reply to the current sign-on stage (`CL_SignonReply`).
    mutating func replyToSignOn() {
        guard source == .localServer || source == .remoteServer else { return }
        switch signOn {
        case 1: forwardToServer("prespawn")
        case 2:
            forwardToServer("name \"\(identity.name)\"\n")
            forwardToServer("color \(identity.color >> 4) \(identity.color & 15)\n")
            forwardToServer("spawn " + identity.spawnParameters)
        case 3: forwardToServer("begin")
        default: break  // Stage 4 only takes the loading plaque down.
        }
    }

    // MARK: Moves

    /// Turns the view by the held buttons and builds this frame's `clc_move` (`CL_BaseMove` and `CL_SendMove`).
    ///
    /// Nothing is returned before sign-on and for the first two moves of a level, which WinQuake doesn't
    /// send. Taking the attack and jump presses from `controls` clears them.
    ///
    /// - Parameters:
    ///   - controls: The held keys and buttons; the attack and jump presses are consumed.
    ///   - settings: The speeds and mouse settings to move by.
    ///   - impulse: The impulse number to send, or 0 for none.
    ///   - frameTime: The host frame's duration, in seconds.
    ///   - mouse: The mouse motion since the last move, across and down, in mouse counts.
    /// - Returns: The bytes of the move message, or `nil` when none is sent.
    public mutating func makeMove(
        controls: inout some MoveControls, settings: MoveSettings, impulse: UInt8, frameTime: Double,
        mouse: SIMD2<Float> = .zero
    ) -> [UInt8]? {
        guard isSignedOn else { return nil }
        adjustAngles(controls: &controls, settings: settings, frameTime: frameTime)
        var move = SIMD3<Float>.zero  // Forward, side and up.
        if controls.isHeld(.strafe) {
            move.y += settings.sideSpeed * controls.keyState(.turnRight)
            move.y -= settings.sideSpeed * controls.keyState(.turnLeft)
        }
        move.y += settings.sideSpeed * controls.keyState(.moveRight)
        move.y -= settings.sideSpeed * controls.keyState(.moveLeft)
        move.z += settings.upSpeed * controls.keyState(.moveUp)
        move.z -= settings.upSpeed * controls.keyState(.moveDown)
        if !controls.isHeld(.keyboardLook) {
            move.x += settings.forwardSpeed * controls.keyState(.forward)
            move.x -= settings.backSpeed * controls.keyState(.back)
        }
        if controls.isHeld(.speed) { move *= settings.moveSpeedKey }
        state.lastForwardMove = move.x
        applyMouse(mouse, to: &move, controls: controls, settings: settings)

        var message = NetworkMessageWriter()
        message.write(ClientCommand.move.rawValue)
        message.writeFloat(Float(state.serverTime))  // For the server's ping times.
        for axis in 0..<3 { message.writeAngle(converting: state.viewAngles[axis]) }
        for axis in 0..<3 { message.write(Int16(truncatingIfNeeded: Int32(saturating: move[axis]))) }
        var buttons: UInt8 = 0
        if controls.takePress(.attack) { buttons |= 1 }
        if controls.takePress(.jump) { buttons |= 2 }
        message.write(buttons)
        message.write(impulse)
        state.moveMessageCount += 1
        return state.moveMessageCount > 2 ? message.bytes : nil
    }

    /// Turns and looks with the keyboard (`CL_AdjustAngles`).
    ///
    /// Yaw is wrapped every frame. Pitch is limited to -70...80 and roll to -50...50.
    ///
    /// - Parameters:
    ///   - controls: The held keys.
    ///   - settings: The turn speeds.
    ///   - frameTime: The host frame's duration, in seconds.
    private mutating func adjustAngles(controls: inout some MoveControls, settings: MoveSettings, frameTime: Double) {
        let speed = Float(controls.isHeld(.speed) ? frameTime * Double(settings.angleSpeedKey) : frameTime)
        var angles = state.viewAngles
        if !controls.isHeld(.strafe) {
            angles.y -= speed * settings.yawSpeed * controls.keyState(.turnRight)
            angles.y += speed * settings.yawSpeed * controls.keyState(.turnLeft)
            angles.y = CMath.angleModulo(angles.y)
        }
        if controls.isHeld(.keyboardLook) {
            stopPitchDrift()
            angles.x -= speed * settings.pitchSpeed * controls.keyState(.forward)
            angles.x += speed * settings.pitchSpeed * controls.keyState(.back)
        }
        let up = controls.keyState(.lookUp)
        let down = controls.keyState(.lookDown)
        angles.x -= speed * settings.pitchSpeed * up
        angles.x += speed * settings.pitchSpeed * down
        if up != 0 || down != 0 { stopPitchDrift() }
        angles.x = min(max(angles.x, -70), 80)
        angles.z = min(max(angles.z, -50), 50)
        state.viewAngles = angles
    }

    /// Applies mouse motion (`IN_MouseMove`): across turns, or strafes; down looks while mouse look is held,
    /// or moves.
    ///
    /// It runs every frame, moved or not, so held mouse look keeps the pitch from drifting back while the
    /// mouse is still. The turn it makes is also added to `mouseTurn`.
    ///
    /// - Parameters:
    ///   - motion: The mouse motion, across and down, before sensitivity.
    ///   - move: The forward, side and up move, which the mouse adds to.
    ///   - controls: The held keys.
    ///   - settings: The mouse sensitivity and speeds.
    private mutating func applyMouse(
        _ motion: SIMD2<Float>, to move: inout SIMD3<Float>, controls: some MoveControls, settings: MoveSettings
    ) {
        let motion = motion * settings.sensitivity
        let isStrafing = controls.isHeld(.strafe)
        let isLooking = controls.isHeld(.mouseLook)
        if isStrafing || (settings.looksStrafe && isLooking) {
            move.y += settings.mouseSide * motion.x
        } else {
            state.viewAngles.y -= settings.mouseYaw * motion.x
            mouseTurn.y -= settings.mouseYaw * motion.x
        }
        if isLooking { stopPitchDrift() }
        if isLooking && !isStrafing {
            let pitch = state.viewAngles.x
            state.viewAngles.x = min(max(pitch + settings.mousePitch * motion.y, -70), 80)
            mouseTurn.x += state.viewAngles.x - pitch
        } else {
            move.x -= settings.mouseForward * motion.y
        }
    }

    /// Returns the pitch and yaw `mouse` would turn the view by if it were sent now.
    ///
    /// It is for drawing the view between host frames, and changes nothing: the next move turns the view by
    /// the same amount. It returns zero when the view isn't the player's, when angles come from a recording
    /// or when `mouse` is zero.
    ///
    /// - Parameters:
    ///   - mouse: The mouse motion, across and down, in mouse counts.
    ///   - controls: The held keys.
    ///   - settings: The mouse sensitivity and speeds.
    /// - Returns: The change in pitch in `x` and yaw in `y`, in degrees.
    public func turn(by mouse: SIMD2<Float>, controls: some MoveControls, settings: MoveSettings) -> SIMD2<Float> {
        guard showsPlayerView, !usesRecordedAngles, mouse != .zero else { return .zero }
        var preview = self
        preview.mouseTurn = .zero
        var move = SIMD3<Float>.zero
        preview.applyMouse(mouse, to: &move, controls: controls, settings: settings)
        return preview.mouseTurn
    }

    // MARK: View angles

    /// `cl.viewangles`: where the player looks.
    ///
    /// Hosts and test drivers may turn it.
    public var viewAngles: SIMD3<Float> {
        get { state.viewAngles }
        set { state.viewAngles = newValue }
    }

    /// Starts the view pitch easing back to level (`V_StartPitchDrift`), as the `centerview` command and
    /// releasing mouse look do.
    ///
    /// - Parameter settings: The settings that give the drift's starting speed.
    public mutating func startPitchDrift(settings: MoveSettings) {
        guard state.lastDriftStop != state.time else { return }  // Something else is keeping it from drifting.
        if state.isDriftStopped || state.pitchVelocity == 0 {
            state.pitchVelocity = settings.centerSpeed
            state.isDriftStopped = false
            state.driftMove = 0
        }
    }

    /// Stops the view pitch drifting (`V_StopPitchDrift`).
    mutating func stopPitchDrift() {
        state.lastDriftStop = state.time
        state.isDriftStopped = true
        state.pitchVelocity = 0
    }

    /// Eases the view pitch toward the server's ideal pitch (`V_DriftPitch`).
    ///
    /// It drifts only on the ground. After a mouse look it waits until the player has run forward for
    /// `v_centermove` seconds.
    ///
    /// - Parameters:
    ///   - settings: The drift speeds and the forward speed that counts as running.
    ///   - frameTime: The host frame's duration, in seconds.
    public mutating func driftPitch(settings: MoveSettings, frameTime: Double) {
        guard state.isOnGround, !usesRecordedAngles else {
            state.driftMove = 0
            state.pitchVelocity = 0
            return
        }
        if state.isDriftStopped {  // Don't count small mouse motion.
            if abs(state.lastForwardMove) < settings.forwardSpeed {
                state.driftMove = 0
            } else {
                state.driftMove = Float(Double(state.driftMove) + frameTime)
            }
            if state.driftMove > settings.centerMove { startPitchDrift(settings: settings) }
            return
        }
        let delta = state.idealPitch - state.viewAngles.x
        guard delta != 0 else {
            state.pitchVelocity = 0
            return
        }
        var move = Float(frameTime * Double(state.pitchVelocity))
        state.pitchVelocity = Float(Double(state.pitchVelocity) + frameTime * Double(settings.centerSpeed))
        if delta > 0 {
            if move > delta {
                state.pitchVelocity = 0
                move = delta
            }
            state.viewAngles.x += move
        } else {
            if move > -delta {
                state.pitchVelocity = 0
                move = -delta
            }
            state.viewAngles.x -= move
        }
    }

    // MARK: Local play

    /// Advances the client's clock by one frame, as `CL_ReadFromServer` does for `cl.time`.
    ///
    /// This also forgets the sounds recorded for the last frame.
    ///
    /// - Parameter delta: The frame's duration, in seconds.
    public mutating func advanceTime(by delta: Double) {
        state.oldTime = state.time
        state.time += delta
        state.sounds.removeAll(keepingCapacity: true)
    }

    /// Returns the console text the server stuffed into the client, for the host's command buffer.
    ///
    /// - Returns: The text, one line each ending in a newline; empty when there is none.
    public mutating func takeStuffedText() -> String {
        var text = ""
        while let line = commands.removeNextLine() { text += line + "\n" }
        return text
    }

    /// Forgets the old level so the client signs on again (`Host_ClearMemory` and `Host_Reconnect_f`).
    public mutating func reset() {
        state = ClientState()
        signOn = 0
    }

    /// Starts sign-on again without forgetting the level (`Host_Reconnect_f`).
    public mutating func reconnect() {
        signOn = 0
    }

    /// Starts a new connection with nothing left over from the last one (`CL_Disconnect` and
    /// `CL_EstablishConnection`).
    ///
    /// The level's profile is kept only for a local server, which has already chosen one.
    ///
    /// ```swift
    /// client.connect(to: .remoteServer)
    /// ```
    ///
    /// - Parameter server: Whether the server runs in this process or over the network.
    public mutating func connect(to server: MessageSource = .localServer) {
        reset()
        outgoing.clear()
        isDisconnected = false
        source = server
        if server != .localServer { levelProfile = nil }
        // `CL_EstablishConnection` starts the new connection with a reliable `clc_nop`.
        if server == .remoteServer { outgoing.write(ClientCommand.nop.rawValue) }
    }
}

extension GameClient {
    /// A Boolean value that indicates whether the screen shows the player's view this frame, so the view
    /// pitch drifts (`V_RenderView` runs `V_CalcRefdef` only when signed on, not paused and not at
    /// intermission).
    public var showsPlayerView: Bool { isSignedOn && state.intermission == nil && !state.isPaused }
}
