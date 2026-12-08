// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake host.c (_Host_Frame, Host_ServerFrame): one process running
// the host, a local server and its client, joined by the loopback driver.
import QuakeAssets
import QuakeClient
import QuakeCommands
import QuakeFoundation
import QuakeServer
import QuakeVM

/// A single-player game: the host loop with a Swift server and client in one process.
///
/// `map e1m1` on the console starts a level; from then on each host frame sends the client's
/// move, runs a server frame and reads the server's messages, in WinQuake's order.
public struct GameSession: Sendable {
    public private(set) var host: GameHost
    var game: LocalGame

    /// Loads `progs.dat` and registers the game's commands and variables on the console.
    public init(assets: GameAssets, interpreter: CommandInterpreter = CommandInterpreter()) throws {
        let file = try assets.files.file("progs.dat")
        let program = try QuakeProgram(data: file.contents, file: file.path)
        var interpreter = interpreter
        LocalGame.register(on: &interpreter)
        // `COM_CheckRegistered`: the registered game has the pop picture.
        let isRegistered = (try? assets.files.file("gfx/pop.lmp")) != nil
        interpreter.setVariable(named: "registered", to: isRegistered ? "1" : "0")
        host = GameHost(interpreter: interpreter)
        game = LocalGame(assets: assets, program: program)
    }

    public var client: GameClient { game.client }
    /// The level being played, or `nil` before the first `map`.
    public var server: GameServer? { game.server }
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

    /// Whether each level records the entities the player touches.
    public var recordsPlayerTouches: Bool {
        get { game.recordsPlayerTouches }
        set { game.recordsPlayerTouches = newValue }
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

    /// Adds elapsed wall time and runs a host frame if the clock accepts it.
    @discardableResult
    public mutating func advance(by delta: Float) -> HostFrame? {
        host.advance(by: delta, running: &game)
    }

    /// The console text printed since the last call: the host's and the server's.
    public mutating func takeConsoleOutput() -> String {
        defer { game.consoleOutput = "" }
        return game.consoleOutput
    }
}

extension GameSession {
    /// Queues `exec quake.rc` and the launch command line, as WinQuake starts.
    public mutating func start(scripts: any ScriptSource, launchArguments: [String] = []) {
        host.start(scripts: scripts, launchArguments: launchArguments)
    }

    /// `Cvar_Set` from outside the console, as a driver script does.
    public mutating func setVariable(named name: String, to value: String) {
        host.interpreter.setVariable(named: name, to: value)
    }
}
