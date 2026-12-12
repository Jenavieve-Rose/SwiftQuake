// SPDX-License-Identifier: GPL-2.0-or-later
// Frame flow follows id Software's WinQuake host.c (_Host_Frame), keys.c (Key_Event) and cl_input.c.
import QuakeClient
import QuakeCommands
import QuakeFoundation

/// Runs the host loop: filters wall time into game frames, turns key presses into bound
/// commands, executes console text, tracks held buttons, and reports what each frame did.
///
/// The host has no knowledge of the server, client or renderer. The caller runs those from
/// the stage handler passed to `advance`, which sees the stages in WinQuake's order.
public struct GameHost: Sendable {
    /// Game time when the first frame starts. WinQuake starts `host_time` at 1.
    public static let startTime = 1.0

    /// The console. The host registers the `+button` and `-button` commands on it.
    public var interpreter: CommandInterpreter {
        // Changing the property inside its own observer does not call the observer again.
        didSet { Self.registerButtonCommands(on: &interpreter) }
    }
    public var role = HostRole()
    public var isTimedemo = false

    public private(set) var clock = HostClock()
    public private(set) var latestFrame: HostFrame?
    public private(set) var buttons = ButtonStates()

    private var gameTime = Self.startTime
    private var lastWallTime: Double?
    private var pendingEvents: [InputEvent] = []
    private var keyboard = KeyboardState()
    var screen = HostScreen()

    public init(interpreter: CommandInterpreter = CommandInterpreter()) {
        var interpreter = interpreter
        Self.registerButtonCommands(on: &interpreter)
        self.interpreter = interpreter
    }

    /// Queues `exec quake.rc` ahead of everything else, the way WinQuake starts a game.
    public mutating func start(scripts: any ScriptSource, launchArguments: [String] = []) {
        interpreter.scripts = scripts
        interpreter.launchArguments = launchArguments
        interpreter.enqueueFirst("exec quake.rc\n")
    }

    public mutating func enqueue(_ event: InputEvent) {
        pendingEvents.append(event)
    }

    /// Mouse motion the next frame will hand to the game (`IN_Move` runs while the keys go to the game).
    var pendingPointerMotion: SIMD2<Double> {
        guard screen.destination == .game else { return .zero }
        return pendingEvents.reduce(into: .zero) { motion, event in
            if case .pointerMotion(let delta) = event { motion += delta }
        }
    }

    /// Releases every key that is down as the window loses focus, so no movement sticks on return.
    ///
    /// Queued input is dropped, and each key that is down sends the commands its release would.
    /// WinQuake's `Key_ClearStates` forgot the keys without releasing their buttons.
    public mutating func loseFocus() {
        pendingEvents.removeAll()
        for command in keyboard.releaseAll(bindings: interpreter.bindings) {
            interpreter.enqueue(command)
        }
    }

    /// Where typed keys go: the game, the console, the chat line or a menu.
    public var keyDestination: KeyDestination { screen.destination }
    /// The player chose to quit, from the quit menu or with `quit` at the console.
    public var isQuitRequested: Bool { screen.isQuitRequested }

    /// The menu sounds asked for since the last call.
    public mutating func takeScreenSounds() -> [String] {
        screen.takeSounds()
    }

    /// The console line, chat line and menu to draw over the game this frame.
    public func screenInput(consoleIsDown: Bool, isConsoleForcedUp: Bool) -> ScreenInput {
        screen.screenInput(
            consoleIsDown: consoleIsDown, isConsoleForcedUp: isConsoleForcedUp, time: gameTime,
            variables: interpreter.variables, bindings: interpreter.bindings)
    }

    /// Opens the console, as `toggleconsole` does when it is up.
    public mutating func openConsole() {
        if screen.destination != .console {
            _ = screen.run(ConsoleCommand(name: "toggleconsole"), context: MenuContext())
        }
    }

    /// Opens the main menu, as WinQuake's start-up does when there is no demo to play.
    public mutating func openMainMenu() {
        _ = screen.run(ConsoleCommand(name: "menu_main"), context: MenuContext())
    }

    /// Forgets the last wall time, so a long sleep does not count as elapsed game time.
    public mutating func resetWallClock() {
        lastWallTime = nil
        clock.discardPartialFrame()
    }

    /// Advances to an absolute wall time in seconds. The first call only records the time.
    @discardableResult
    public mutating func advance(
        toWallTime wallTime: Double,
        performing handleStage: (HostStage) -> Void = { _ in }
    ) -> HostFrame? {
        guard wallTime.isFinite else { return nil }
        defer { lastWallTime = wallTime }
        guard let lastWallTime, wallTime >= lastWallTime else { return nil }
        return advance(by: Float(wallTime - lastWallTime), performing: handleStage)
    }

    /// Adds elapsed wall time and runs a host frame if the clock accepts it.
    @discardableResult
    public mutating func advance(
        by delta: Float,
        performing handleStage: (HostStage) -> Void = { _ in }
    ) -> HostFrame? {
        withoutActuallyEscaping(handleStage) { handleStage in
            var runner = StageCallback(handleStage: handleStage)
            return advance(by: delta, running: &runner)
        }
    }

    /// Adds elapsed wall time and runs a host frame if the clock accepts it, with `runner`
    /// running the commands the host does not know as the console reaches them and each stage
    /// in turn.
    @discardableResult
    public mutating func advance(by delta: Float, running runner: inout some HostFrameRunner) -> HostFrame? {
        let durationOverride = interpreter.variables.number(.hostFrameRate)
        guard clock.advance(by: delta, isTimedemo: isTimedemo, frameDurationOverride: durationOverride) else {
            return nil
        }

        var pointerMotion = SIMD2<Double>.zero
        var forwardedCommands: [ConsoleCommand] = []
        var consoleOutput = ""
        let stages = role.stages

        for stage in stages {
            switch stage {
            case .input:
                pointerMotion = processPendingEvents(output: &consoleOutput, context: runner.menuContext)
                for command in screen.updateTimers(realTime: clock.realTime) { interpreter.enqueue(command) }
            case .commands:
                consoleOutput += runCommands(forwardingTo: &runner, forwarded: &forwardedCommands)
            case .server:
                gameTime += clock.frameDuration
            case .sendClientCommand where !role.runsLocalServer:
                gameTime += clock.frameDuration
            default:
                break
            }
            perform(stage, running: &runner, pointerMotion: pointerMotion)
        }

        let frame = HostFrame(
            number: (latestFrame?.number ?? 0) + 1,
            time: gameTime,
            duration: clock.frameDuration,
            pointerMotion: pointerMotion,
            buttons: buttons,
            forwardedCommands: forwardedCommands,
            consoleOutput: consoleOutput,
            stages: stages
        )
        latestFrame = frame
        return frame
    }

    /// Hands one stage the buttons, variables and input, then takes back what it changed.
    private mutating func perform(
        _ stage: HostStage, running runner: inout some HostFrameRunner, pointerMotion: SIMD2<Double>
    ) {
        var controls = HostControls(
            buttons: buttons, variables: interpreter.variables, frameDuration: clock.frameDuration)
        controls.keyDestination = screen.destination
        controls.pointerMotion = pointerMotion
        controls.realTime = clock.realTime
        runner.perform(stage, controls: &controls)
        buttons = controls.buttons
        if controls.variables != interpreter.variables { takeAssignments(from: controls.variables) }
        if !controls.queuedText.isEmpty { interpreter.enqueue(controls.queuedText) }
    }

    /// `Cbuf_Execute`: the host runs `+button` and `-button`; every other registered command
    /// goes to the runner when the console reaches it.
    private mutating func runCommands(
        forwardingTo runner: inout some HostFrameRunner, forwarded: inout [ConsoleCommand]
    ) -> String {
        var buttons = self.buttons
        var screen = self.screen
        defer {
            self.buttons = buttons
            self.screen = screen
        }
        let menuContext = runner.menuContext
        return interpreter.executeWithContext { command, context in
            if let output = Self.runButtonCommand(command, on: &buttons) { return output }
            if let output = screen.run(command, context: menuContext) { return output }
            forwarded.append(command)
            return runner.run(command, context: &context)
        }
    }

    /// Copies the values a stage assigned into the console's variables.
    private mutating func takeAssignments(from variables: ConsoleVariables) {
        for (name, value) in variables.assignments where interpreter.variables.value(named: name) != value {
            interpreter.setVariable(named: name, to: value)
        }
    }

    // MARK: Input

    private mutating func processPendingEvents(output: inout String, context: MenuContext) -> SIMD2<Double> {
        var motion = SIMD2<Double>.zero
        for event in pendingEvents {
            switch event {
            case .key(let key):
                let result = keyboard.handle(
                    key, bindings: interpreter.bindings, destination: screen.destination,
                    isConsoleForcedUp: context.isConsoleForcedUp)
                output += result.output
                for command in result.commands { interpreter.enqueue(command) }
                if let command = wheelWeaponCommand(for: key, result: result) { interpreter.enqueue(command) }
                var screen = self.screen
                if result.isEscape { screen.pressEscape(context: context, interpreter: &interpreter) }
                if let typed = result.typed {
                    output += screen.type(typed, context: context, interpreter: &interpreter)
                }
                self.screen = screen
            case .pointerMotion(let delta):
                // Only the game turns with the mouse (IN_Move runs while the keys go to the game).
                if screen.destination == .game { motion += delta }
            }
        }
        pendingEvents.removeAll(keepingCapacity: true)
        return motion
    }

    /// `cl_wheelweapons`: in the game, an unbound wheel turn picks the next weapon (down) or the previous (up).
    /// A binding on the wheel always wins.
    private func wheelWeaponCommand(for event: KeyEvent, result: KeyboardState.Result) -> String? {
        guard event.isPressed, screen.destination == .game, result.commands.isEmpty, result.typed == nil,
            interpreter.bindings[event.key] == nil,
            QuakeNumber.value(of: interpreter.variables.value(named: "cl_wheelweapons") ?? "0") != 0
        else { return nil }
        switch event.key {
        case .mouseWheelDown: return "impulse 10\n"
        case .mouseWheelUp: return "impulse 12\n"
        default: return nil
        }
    }

    /// Registers `+button` and `-button` for every action, once per interpreter.
    private static func registerButtonCommands(on interpreter: inout CommandInterpreter) {
        guard !interpreter.isCommandRegistered("+" + ButtonAction.forward.commandName) else { return }
        for name in HostScreen.commands { interpreter.registerCommand(name) }
        for action in ButtonAction.allCases {
            interpreter.registerCommand("+" + action.commandName)
            interpreter.registerCommand("-" + action.commandName)
        }
    }

    /// Runs `+button` or `-button` and returns its console text, or `nil` for any other command.
    /// The first argument is the key number; without one the console itself is the key.
    private static func runButtonCommand(_ command: ConsoleCommand, on buttons: inout ButtonStates) -> String? {
        guard let prefix = command.name.first, prefix == "+" || prefix == "-",
            let action = ButtonAction(commandName: String(command.name.dropFirst()))
        else { return nil }
        let argument = command.arguments.first ?? ""
        let key = argument.isEmpty ? nil : QuakeNumber.leadingInteger(of: argument)
        if prefix == "+" {
            return buttons[action].press(byKey: key ?? KeyboardState.consoleKey)
        }
        buttons[action].release(byKey: key)
        return ""
    }
}
