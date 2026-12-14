// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake host.c (_Host_Frame): the work a frame does outside the host.
import QuakeCommands

/// A type that runs the parts of a host frame the host itself does not: game commands such as `map`, the
/// client's move, the server frame and the screen.
///
/// ``GameHost/advance(by:running:)`` calls ``run(_:context:)`` for each command the host doesn't handle as
/// the console reaches it, and ``perform(_:controls:)`` once for each ``HostStage`` of the frame.
/// ``GameSession`` makes the single-player runner; ``StageCallback`` adapts a closure for hosts that only
/// watch the stages.
///
/// ```swift
/// struct Watcher: HostFrameRunner {
///     mutating func run(_ command: ConsoleCommand, context: inout CommandContext) -> String { "" }
///     mutating func perform(_ stage: HostStage, controls: inout HostControls) {}
/// }
/// var watcher = Watcher()
/// host.advance(by: 0.014, running: &watcher)
/// ```
public protocol HostFrameRunner {
    /// Runs a registered command the host does not handle, when the console reaches it.
    ///
    /// - Parameters:
    ///   - command: The command and its arguments.
    ///   - context: The console state the command may change.
    /// - Returns: The console text the command prints, or an empty string.
    mutating func run(_ command: ConsoleCommand, context: inout CommandContext) -> String

    /// Runs one stage of the frame.
    ///
    /// - Parameters:
    ///   - stage: The stage to run.
    ///   - controls: The buttons, variables and input the stage may use and change. The host copies the
    ///     changes back when the call returns.
    mutating func perform(_ stage: HostStage, controls: inout HostControls)

    /// What the menus and console need to know of the game.
    var menuContext: MenuContext { get }
}

extension HostFrameRunner {
    /// An empty ``MenuContext``, for runners that know nothing of the game.
    public var menuContext: MenuContext { MenuContext() }
}

/// What a stage may use of the host: the buttons, which reading clears, the console variables,
/// and the console text to queue for the next pass of the command buffer.
///
/// ``GameHost`` makes a fresh value for each stage, passes it to ``HostFrameRunner/perform(_:controls:)``
/// and then copies the buttons, any changed variables and the queued text back into the host.
///
/// ```swift
/// func perform(_ stage: HostStage, controls: inout HostControls) {
///     if stage == .sendClientCommand { move(using: controls.buttons, turn: controls.pointerMotion) }
/// }
/// ```
public struct HostControls: Sendable {
    /// The state of every button; a stage may read and clear them.
    public var buttons: ButtonStates
    /// The console variables; a stage may assign registered ones, as QuakeC's `cvar_set` does.
    public var variables: ConsoleVariables
    /// `host_frametime` as the clock gave it, in seconds.
    public let frameDuration: Double
    /// `Cbuf_AddText`: text such as the server's `localcmd` or the client's stuffed commands.
    public var queuedText = ""
    /// `key_dest`: where typed keys go this frame.
    public var keyDestination: KeyDestination = .game
    /// Mouse movement since the last frame, in mouse counts; down is positive.
    public var pointerMotion = SIMD2<Double>.zero
    /// `realtime`: seconds of wall time the host has run, the clock connections time out by.
    public var realTime = 0.0

    /// Creates the controls for one stage.
    ///
    /// The key destination, pointer motion and real time start at their defaults; the host sets them.
    ///
    /// - Parameters:
    ///   - buttons: The current state of every button.
    ///   - variables: The console variables.
    ///   - frameDuration: The game time of the frame, in seconds.
    public init(buttons: ButtonStates, variables: ConsoleVariables, frameDuration: Double) {
        self.buttons = buttons
        self.variables = variables
        self.frameDuration = frameDuration
    }
}

/// Adapts a stage callback to `HostFrameRunner` for hosts that only watch the stages.
///
/// ``GameHost/advance(by:performing:)`` makes one for the closure it is given. It runs no commands and
/// changes no controls.
///
/// ```swift
/// var runner = StageCallback(handleStage: { stage in print(stage) })
/// host.advance(by: 0.014, running: &runner)
/// ```
struct StageCallback: HostFrameRunner {
    /// The closure called once for each stage of the frame.
    let handleStage: (HostStage) -> Void

    /// Runs nothing.
    ///
    /// - Parameters:
    ///   - command: The command, which is ignored.
    ///   - context: The console state, which is left alone.
    /// - Returns: An empty string.
    mutating func run(_ command: ConsoleCommand, context: inout CommandContext) -> String { "" }

    /// Calls ``handleStage`` with `stage`.
    ///
    /// - Parameters:
    ///   - stage: The stage to report.
    ///   - controls: The controls, which are left alone.
    mutating func perform(_ stage: HostStage, controls: inout HostControls) {
        handleStage(stage)
    }
}
