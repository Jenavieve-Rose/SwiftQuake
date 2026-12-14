// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake host.c (_Host_Frame, Host_ServerFrame): one process running
// the host, a local server and its client, joined by the loopback driver.
import QuakeAssets
import QuakeClient
import QuakeCommands
import QuakeFoundation
import QuakeNetworking
import QuakeServer
import QuakeVM

/// A single-player game: the host loop with a Swift server and client in one process.
///
/// `map e1m1` on the console starts a level; from then on each host frame sends the client's
/// move, runs a server frame and reads the server's messages, in WinQuake's order.
///
/// The session joins ``GameHost`` (input, console, clock) to a `LocalGame` (the server, client and
/// network) and adds what a window needs: ``displayFrame`` and ``displayHUD`` for the renderer,
/// ``takeMenuSounds()`` and ``takeConsoleOutput()`` for the app, and a few settings the app can change.
///
/// Each level loads under the classic or the extended engine profile. ``ProfileSelection`` chooses one from the
/// level's content, unless ``forcedProfile`` names one. When the player types `game` with a folder name,
/// ``requestedGames`` tells the app which game to open in place of this session.
///
/// ```swift
/// var session = try GameSession(assets: assets)
/// session.start(scripts: profile)
/// session.enqueue(.key(KeyEvent(key: .enter, isPressed: true)))
/// session.advance(by: Float(frameTime))
/// if let frame = session.displayFrame { render(frame) }
/// ```
public struct GameSession: Sendable {
    /// The host loop: clock, input, console and menus.
    public private(set) var host: GameHost

    /// The server, client and network the host runs each frame.
    var game: LocalGame

    /// The frame rate the app measured, drawn in the screen's top right corner while `scr_showfps` is on.
    public var framesPerSecond: Int?
    /// How much of the game's console output has been passed to the client's console.
    private var consoleOutputShown = 0

    /// Works out where the level was drawn between the last two host frames, for `cl_smoothmotion`.
    private var smoother = MotionSmoother()

    /// Loads `progs.dat` and registers the game's commands and variables on the console.
    ///
    /// `transport` opens UDP sockets for network play; pass `nil` to play only locally (`-nolan`).
    ///
    /// - Parameters:
    ///   - assets: The game's files, including `progs.dat`.
    ///   - interpreter: The console to run, with whatever is already registered on it.
    ///   - transport: Opens the sockets for network play, or `nil` for local play only.
    /// - Throws: An error from reading `progs.dat` when it is missing or isn't a valid program.
    public init(
        assets: GameAssets, interpreter: CommandInterpreter = CommandInterpreter(),
        transport: (any DatagramNetwork)? = UDPTransport()
    ) throws {
        let file = try assets.files.file("progs.dat")
        let program = try QuakeProgram(data: file.contents, file: file.path)
        var interpreter = interpreter
        LocalGame.register(on: &interpreter)
        // `COM_CheckRegistered`: the registered game has the pop picture.
        let isRegistered = (try? assets.files.file("gfx/pop.lmp")) != nil
        interpreter.setVariable(named: "registered", to: isRegistered ? "1" : "0")
        host = GameHost(interpreter: interpreter)
        game = LocalGame(assets: assets, program: program, transport: transport)
    }

    /// The client's view of the game: its entities, status and console.
    public var client: GameClient { game.client }

    /// The level being played, or `nil` before the first `map`.
    public var server: GameServer? { game.server }
    /// Changes the running level directly, for scripted checks; does nothing before the first `map`.
    ///
    /// - Parameter body: Called once with the server, which it may change. It isn't called before the
    ///   first `map`.
    /// - Throws: Whatever `body` throws, as a `VirtualMachineError`. The server is kept either way.
    public mutating func changeServer(
        _ body: (inout GameServer) throws(VirtualMachineError) -> Void
    ) throws(VirtualMachineError) {
        guard var server = game.server else { return }
        game.server = nil
        defer { game.server = server }
        try body(&server)
    }

    /// The latest snapshot for the renderer.
    public var latestRenderFrame: RenderFrame? { game.latestRenderFrame }
    /// Why the last level stopped, as `Host_Error` would print it.
    public var lastError: String? { game.lastError }

    /// Where saved games are written and read.
    public var saveDirectory: SaveDirectory? {
        get { game.saves }
        set { game.saves = newValue }
    }

    /// Which video menu Options opens: WinQuake's mode list for the software renderer, display settings for
    /// the Metal renderer.
    public var videoMenu: VideoMenuKind {
        get { game.videoMenu }
        set { game.videoMenu = newValue }
    }

    /// A Boolean value that indicates whether each level records the entities the player touches.
    public var recordsPlayerTouches: Bool {
        get { game.recordsPlayerTouches }
        set { game.recordsPlayerTouches = newValue }
    }

    /// The engine profile every level loads with, or `nil` to select one for each level by its content.
    ///
    /// A change takes effect when the next level loads. When it is `nil`, ``ProfileSelection`` chooses: classic,
    /// unless the level or its QuakeC needs the extended profile. The app leaves it `nil`; scripted play sets it
    /// to compare one profile with a reference.
    ///
    /// ```swift
    /// var session = try GameSession(assets: assets)
    /// session.forcedProfile = .extended
    /// ```
    public var forcedProfile: EngineProfile? {
        get { game.forcedProfile }
        set { game.forcedProfile = newValue }
    }

    /// A Boolean value that indicates whether every message the local server delivers to this client is kept,
    /// for the wire golden.
    ///
    /// ``WireGolden`` pins those bytes, so a change to the protocol code can prove it changed nothing. Messages
    /// from a server over the network aren't kept. Setting it to `true` again keeps what is already recorded;
    /// setting it to `false` discards it. ``takeServerDatagrams()`` returns the messages.
    public var recordsServerDatagrams: Bool {
        get { game.serverDatagrams != nil }
        set { game.serverDatagrams = newValue ? (game.serverDatagrams ?? []) : nil }
    }

    /// Returns the messages recorded since the last call, oldest first, and forgets them.
    ///
    /// Recording goes on afterwards.
    ///
    /// ```swift
    /// session.recordsServerDatagrams = true
    /// // Run the frames to record, then:
    /// let datagrams = session.takeServerDatagrams()
    /// ```
    ///
    /// - Returns: The reliable and unreliable messages the client received from the local server, or an empty
    ///   array when ``recordsServerDatagrams`` is `false`.
    public mutating func takeServerDatagrams() -> [ChannelMessage] {
        defer { if game.serverDatagrams != nil { game.serverDatagrams = [] } }
        return game.serverDatagrams ?? []
    }

    /// Where the player looks (`cl.viewangles`); a driver may turn it between frames.
    public var viewAngles: SIMD3<Float> {
        get { game.client.viewAngles }
        set { game.client.viewAngles = newValue }
    }

    /// Adds console text after what is pending (`Cbuf_AddText`).
    ///
    /// - Parameter text: The commands to run, each ending in a newline.
    public mutating func enqueue(_ text: String) {
        host.interpreter.enqueue(text)
    }

    /// Queues a key or mouse motion for the next frame.
    ///
    /// - Parameter event: The event to handle when the next frame runs.
    public mutating func enqueue(_ event: InputEvent) {
        host.enqueue(event)
    }

    /// Adds elapsed wall time and runs a host frame if the clock accepts it.
    ///
    /// What the frame printed also goes to the console the player sees.
    ///
    /// Also updates the motion smoother whether or not a frame ran.
    ///
    /// - Parameter delta: The wall time since the last call, in seconds.
    /// - Returns: The frame that ran, or `nil` if the clock rejected it.
    @discardableResult
    public mutating func advance(by delta: Float) -> HostFrame? {
        host.role = game.hostRole
        host.isTimedemo = game.timedemo != nil
        let shown = game.latestRenderFrame
        let frame = host.advance(by: delta, running: &game)
        smoother.advance(by: delta, ranFrame: frame != nil, replacing: shown)
        let printed = (frame?.consoleOutput ?? "") + game.consoleOutput.dropFirst(consoleOutputShown)
        consoleOutputShown = game.consoleOutput.count
        if !printed.isEmpty { game.client.appendPrinted(printed) }
        return frame
    }

    /// Leaves the game and closes the network, as `Host_Shutdown` does.
    ///
    /// The server (if any) tells its players it is going, the client tells its server it is leaving, and
    /// every socket closes. Call it before quitting.
    public mutating func shutDown() {
        game.disconnect()
        game.network.closeAll()
        game.multiplayer.isListening = false
    }

    /// The level as this screen refresh shows it, with the console line, chat line and menu added; `nil`
    /// before a level is shown.
    ///
    /// On a screen faster than the host it is part of the way between the last two frames.
    public var displayFrame: RenderFrame? {
        guard var frame = game.latestRenderFrame else { return nil }
        if smoothsMotion {
            frame = frame.drawn(since: smoother.previous, fraction: smoother.fraction, turn: pendingTurn)
        }
        frame.hud.screen = screenInput(consoleHeight: frame.hud.consoleHeight)
        frame.hud.teamPlay = teamPlay
        frame.palette = GammaTable.apply(gamma: gamma, to: frame.palette)
        return frame
    }

    /// The 2D layer alone, for when there is no level to draw: the console and the menus.
    public var displayHUD: HUDState {
        var hud = game.client.hudState()
        hud.screen = screenInput(consoleHeight: hud.consoleHeight)
        hud.teamPlay = teamPlay
        return hud
    }

    /// The game palette with the brightness setting applied, for `displayHUD`.
    public var screenPalette: [UInt8] {
        GammaTable.apply(
            gamma: gamma,
            to: (0..<256).flatMap { index in
                let color = game.assets.palette.colors[index]
                return [color.x, color.y, color.z]
            })
    }

    /// A Boolean value that indicates whether frames are drawn between host frames (`cl_smoothmotion`).
    ///
    /// It is `false` during a `timedemo`, which draws each of its frames once, as recorded.
    private var smoothsMotion: Bool {
        game.timedemo == nil
            && QuakeNumber.value(of: host.interpreter.variables.value(named: "cl_smoothmotion") ?? "0") != 0
    }

    /// How far the mouse has turned the view since the last host frame.
    private var pendingTurn: SIMD2<Float> {
        guard game.demo == nil else { return .zero }
        return game.client.turn(
            by: SIMD2<Float>(host.pendingPointerMotion), controls: host.buttons,
            settings: MoveSettings(host.interpreter.variables))
    }

    /// `teamplay`, which the status bar reads on the client's machine.
    private var teamPlay: Float {
        QuakeNumber.value(of: host.interpreter.variables.value(named: "teamplay") ?? "0")
    }

    /// `gamma`, 0.5 to 1; lower is brighter.
    private var gamma: Float {
        min(max(QuakeNumber.value(of: host.interpreter.variables.value(named: "gamma") ?? "1"), 0.5), 1)
    }

    /// Where typed keys go.
    public var keyDestination: KeyDestination { host.keyDestination }
    /// A Boolean value that indicates whether the player chose to quit.
    public var isQuitRequested: Bool { host.isQuitRequested }

    /// The folders the `game` command asked to switch to, oldest first, or `nil` when it hasn't asked.
    ///
    /// An empty array asks for `id1` alone. The session only records the request, and the value stays until the
    /// app acts on it. The app then does what vkQuake's `COM_SwitchGame` (`common.c`) does: it writes the
    /// configuration, ends this game and opens the new one in another session.
    public var requestedGames: [String]? { game.requestedGames }

    /// Returns the menu sounds to play, once each, and forgets them.
    ///
    /// - Returns: The names of the sounds, in the order they were asked for.
    public mutating func takeMenuSounds() -> [String] {
        host.takeScreenSounds()
    }

    /// Returns the console, chat and menu to draw, with the frame rate added.
    ///
    /// - Parameter consoleHeight: How far down the console is drawn; above 0 means it is showing.
    /// - Returns: The 2D layer's console, chat line, menu and frame-rate counter.
    private func screenInput(consoleHeight: Float) -> ScreenInput {
        var input = host.screenInput(consoleIsDown: consoleHeight > 0, isConsoleForcedUp: !game.client.isSignedOn)
        input.framesPerSecond = framesPerSecond
        return input
    }

    /// A Boolean value that indicates whether a `timedemo` is playing, so the app can run frames as fast as
    /// they come.
    public var isTimedemoPlaying: Bool { game.timedemo != nil }

    /// Returns the console text printed since the last call: the host's and the server's.
    ///
    /// - Returns: The text, which is then forgotten.
    public mutating func takeConsoleOutput() -> String {
        defer {
            game.consoleOutput = ""
            consoleOutputShown = 0
        }
        return game.consoleOutput
    }
}

extension GameSession {
    /// Queues `exec quake.rc` and the launch command line, as WinQuake starts.
    ///
    /// - Parameters:
    ///   - scripts: Where `exec` finds script files, such as a ``GameProfile``.
    ///   - launchArguments: The command line the game was started with.
    public mutating func start(scripts: any ScriptSource, launchArguments: [String] = []) {
        host.start(scripts: scripts, launchArguments: launchArguments)
    }

    /// Opens the main menu, as WinQuake's start-up does once its demos are skipped.
    public mutating func openMainMenu() {
        host.openMainMenu()
    }

    /// Releases every key when the window loses focus, so nothing stays held on return.
    public mutating func loseFocus() {
        host.loseFocus()
    }

    /// Forgets the last wall time, so the gap after sleep or a long stall doesn't count as game time.
    public mutating func resetWallClock() {
        host.resetWallClock()
    }

    /// Sets a console variable from outside the console, as a driver script does (`Cvar_Set`).
    ///
    /// - Parameters:
    ///   - name: The variable's name.
    ///   - value: The new value, as the console would type it.
    public mutating func setVariable(named name: String, to value: String) {
        host.interpreter.setVariable(named: name, to: value)
    }
}
