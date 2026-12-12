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
public struct GameSession: Sendable {
    public private(set) var host: GameHost
    var game: LocalGame
    /// The frame rate the app measured, drawn in the screen's top right corner while `scr_showfps` is on.
    public var framesPerSecond: Int?
    /// How much of the game's console output has been passed to the client's console.
    private var consoleOutputShown = 0
    private var smoother = MotionSmoother()

    /// Loads `progs.dat` and registers the game's commands and variables on the console.
    /// `transport` opens UDP sockets for network play; pass `nil` to play only locally (`-nolan`).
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

    public var client: GameClient { game.client }
    /// The level being played, or `nil` before the first `map`.
    public var server: GameServer? { game.server }
    /// Changes the running level directly, for scripted checks; does nothing before the first `map`.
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

    /// Whether the console or a menu has the keyboard, which stops the world in single player
    /// (`key_dest != key_game`).
    public var isMenuOpen: Bool {
        get { game.isMenuOpen }
        set { game.isMenuOpen = newValue }
    }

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

    /// Whether each level records the entities the player touches.
    public var recordsPlayerTouches: Bool {
        get { game.recordsPlayerTouches }
        set { game.recordsPlayerTouches = newValue }
    }

    /// A profile every level loads with, in place of the selection by content; `nil` selects per level.
    public var forcedProfile: EngineProfile? {
        get { game.forcedProfile }
        set { game.forcedProfile = newValue }
    }

    /// Whether every message the local server delivers to this client is kept, for the wire golden.
    public var recordsServerDatagrams: Bool {
        get { game.serverDatagrams != nil }
        set { game.serverDatagrams = newValue ? (game.serverDatagrams ?? []) : nil }
    }

    /// The messages recorded since the last call, oldest first.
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
    public mutating func enqueue(_ text: String) {
        host.interpreter.enqueue(text)
    }

    public mutating func enqueue(_ event: InputEvent) {
        host.enqueue(event)
    }

    /// Adds elapsed wall time and runs a host frame if the clock accepts it. What the frame printed also goes
    /// to the console the player sees.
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

    /// `Host_Shutdown`'s network part: the server (if any) tells its players it is going, the
    /// client tells its server it is leaving, and every socket closes. Call it before quitting.
    public mutating func shutDown() {
        game.disconnect()
        game.network.closeAll()
        game.multiplayer.isListening = false
    }

    /// The level as this screen refresh shows it, with the console line, chat line and menu added; `nil` before
    /// a level is shown. On a screen faster than the host it is part of the way between the last two frames.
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

    /// `cl_smoothmotion`; a `timedemo` draws each of its frames once, as recorded.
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
    /// The player chose to quit.
    public var isQuitRequested: Bool { host.isQuitRequested }
    /// The folders `game` asked to switch to, oldest first (empty for `id1`), until the app does so.
    public var requestedGames: [String]? { game.requestedGames }

    /// Menu sounds to play, once each.
    public mutating func takeMenuSounds() -> [String] {
        host.takeScreenSounds()
    }

    private func screenInput(consoleHeight: Float) -> ScreenInput {
        var input = host.screenInput(consoleIsDown: consoleHeight > 0, isConsoleForcedUp: !game.client.isSignedOn)
        input.framesPerSecond = framesPerSecond
        return input
    }

    /// Whether a `timedemo` is playing, so the app can run frames as fast as they come.
    public var isTimedemoPlaying: Bool { game.timedemo != nil }

    /// The console text printed since the last call: the host's and the server's.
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

    /// After sleep or a long stall: the gap does not count as game time.
    public mutating func resetWallClock() {
        host.resetWallClock()
    }

    /// `Cvar_Set` from outside the console, as a driver script does.
    public mutating func setVariable(named name: String, to value: String) {
        host.interpreter.setVariable(named: name, to: value)
    }
}
