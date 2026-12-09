// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake host.c (_Host_Frame): the work a frame does outside the host.
import QuakeCommands

/// Runs the parts of a host frame the host itself does not: game commands such as `map`, the
/// client's move, the server frame and the screen.
public protocol HostFrameRunner {
    /// Runs a registered command the host does not handle, when the console reaches it.
    /// Returns the console text it prints.
    mutating func run(_ command: ConsoleCommand, context: inout CommandContext) -> String

    /// Runs one stage of the frame.
    mutating func perform(_ stage: HostStage, controls: inout HostControls)

    /// What the menus and console need to know of the game.
    var menuContext: MenuContext { get }
}

extension HostFrameRunner {
    public var menuContext: MenuContext { MenuContext() }
}

/// What a stage may use of the host: the buttons, which reading clears, the console variables,
/// and the console text to queue for the next pass of the command buffer.
public struct HostControls: Sendable {
    public var buttons: ButtonStates
    /// The console variables; a stage may assign registered ones, as QuakeC's `cvar_set` does.
    public var variables: ConsoleVariables
    /// `host_frametime` as the clock gave it.
    public let frameDuration: Double
    /// `Cbuf_AddText`: text such as the server's `localcmd` or the client's stuffed commands.
    public var queuedText = ""
    /// `key_dest`: where typed keys go this frame.
    public var keyDestination: KeyDestination = .game
    /// Mouse movement since the last frame, in mouse counts; down is positive.
    public var pointerMotion = SIMD2<Double>.zero
    /// `realtime`: seconds of wall time the host has run, the clock connections time out by.
    public var realTime = 0.0

    public init(buttons: ButtonStates, variables: ConsoleVariables, frameDuration: Double) {
        self.buttons = buttons
        self.variables = variables
        self.frameDuration = frameDuration
    }
}

/// Adapts a stage callback to `HostFrameRunner` for hosts that only watch the stages.
struct StageCallback: HostFrameRunner {
    let handleStage: (HostStage) -> Void

    mutating func run(_ command: ConsoleCommand, context: inout CommandContext) -> String { "" }

    mutating func perform(_ stage: HostStage, controls: inout HostControls) {
        handleStage(stage)
    }
}
