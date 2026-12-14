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
///
/// The members work together like this: ``enqueue(_:)`` collects keys and mouse motion; each call to an
/// `advance` method adds wall time to ``clock``, and if the clock accepts a frame the host handles the
/// queued input (with its keyboard state and the console's bindings), runs the console's pending text on
/// ``interpreter``, tracks ``buttons``, and hands each ``HostStage`` to the caller. The result is a
/// ``HostFrame``, also kept in ``latestFrame``. ``GameSession`` wraps a host with a server and client.
///
/// ```swift
/// var host = GameHost()
/// host.start(scripts: profile)
/// host.enqueue(.key(KeyEvent(key: .upArrow, isPressed: true)))
/// if let frame = host.advance(toWallTime: now, performing: { stage in print(stage) }) {
///     print(frame.number, frame.duration)
/// }
/// ```
public struct GameHost: Sendable {
    /// Game time when the first frame starts.
    ///
    /// WinQuake starts `host_time` at 1.
    public static let startTime = 1.0

    /// The console, which runs commands and holds the variables.
    ///
    /// The host registers the `+button` and `-button` commands on it.
    public var interpreter: CommandInterpreter {
        // Changing the property inside its own observer does not call the observer again.
        didSet { Self.registerButtonCommands(on: &interpreter) }
    }
    /// Which stages each frame runs, set by the caller to match how the game is connected.
    public var role = HostRole()

    /// A Boolean value that indicates whether a timedemo is playing, which makes the clock accept every frame.
    public var isTimedemo = false

    /// The clock that decides which frames run and how long each lasts.
    public private(set) var clock = HostClock()

    /// The last frame that ran, or `nil` before the first.
    public private(set) var latestFrame: HostFrame?

    /// The state of every `+button` action, changed by the `+` and `-` commands.
    public private(set) var buttons = ButtonStates()

    /// Game time in seconds (`host_time`), which grows by each frame's duration in the server stage.
    private var gameTime = Self.startTime

    /// The wall time given to the last `advance(toWallTime:)`, or `nil` when there isn't one to measure from.
    private var lastWallTime: Double?

    /// The keys and mouse motion queued since the last frame.
    private var pendingEvents: [InputEvent] = []

    /// Which keys are down and how typed keys repeat and translate.
    private var keyboard = KeyboardState()

    /// The console line, chat line, menus and where typed keys go.
    var screen = HostScreen()

    /// Creates a host and registers the `+button` and `-button` commands on its console.
    ///
    /// - Parameter interpreter: The console to run, with whatever commands and variables are already on it.
    public init(interpreter: CommandInterpreter = CommandInterpreter()) {
        var interpreter = interpreter
        Self.registerButtonCommands(on: &interpreter)
        self.interpreter = interpreter
    }

    /// Queues `exec quake.rc` ahead of everything else, the way WinQuake starts a game.
    ///
    /// - Parameters:
    ///   - scripts: Where `exec` finds script files, such as a ``GameProfile``.
    ///   - launchArguments: The command line the game was started with, for the commands that read it.
    public mutating func start(scripts: any ScriptSource, launchArguments: [String] = []) {
        interpreter.scripts = scripts
        interpreter.launchArguments = launchArguments
        interpreter.enqueueFirst("exec quake.rc\n")
    }

    /// Queues a key or mouse motion for the next frame's input stage.
    ///
    /// - Parameter event: The event to handle when the next frame runs.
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
    /// A Boolean value that indicates whether the player chose to quit, from the quit menu or with `quit` at
    /// the console.
    public var isQuitRequested: Bool { screen.isQuitRequested }

    /// Returns the menu sounds asked for since the last call, and forgets them.
    ///
    /// - Returns: The names of the sounds to play, in the order they were asked for.
    public mutating func takeScreenSounds() -> [String] {
        screen.takeSounds()
    }

    /// Returns the console line, chat line and menu to draw over the game this frame.
    ///
    /// - Parameters:
    ///   - consoleIsDown: Whether any of the console is showing.
    ///   - isConsoleForcedUp: Whether no level is shown, so the console fills the screen (`con_forcedup`).
    /// - Returns: What the renderer needs to draw the 2D layer's console, chat and menu.
    public func screenInput(consoleIsDown: Bool, isConsoleForcedUp: Bool) -> ScreenInput {
        screen.screenInput(
            consoleIsDown: consoleIsDown, isConsoleForcedUp: isConsoleForcedUp, time: gameTime,
            variables: interpreter.variables, bindings: interpreter.bindings)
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

    /// Advances to an absolute wall time in seconds.
    ///
    /// The first call only records the time.
    ///
    /// The time since the last call is passed to ``advance(by:performing:)``. A time that is earlier than
    /// the last, or isn't finite, runs no frame.
    ///
    /// - Parameters:
    ///   - wallTime: A monotonic time, in seconds.
    ///   - handleStage: Called once for each stage of the frame, in order, with the stage. It isn't called
    ///     when the clock rejects the frame.
    /// - Returns: The frame that ran, or `nil` if none did.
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
    ///
    /// - Parameters:
    ///   - delta: The wall time since the last call, in seconds.
    ///   - handleStage: Called once for each stage of the frame, in order, with the stage.
    /// - Returns: The frame that ran, or `nil` if the clock rejected it.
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
    ///
    /// The stages run in the order ``role`` gives. The host handles input, console text and the clock's
    /// game time itself; `runner` is called for every stage after that. See ``HostFrameRunner``.
    ///
    /// ```swift
    /// var runner = MyRunner()
    /// let frame = host.advance(by: 0.014, running: &runner)
    /// ```
    ///
    /// - Parameters:
    ///   - delta: The wall time since the last call, in seconds.
    ///   - runner: Runs the commands the host doesn't know and each stage of the frame.
    /// - Returns: The frame that ran, or `nil` if the clock rejected it.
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
    ///
    /// - Parameters:
    ///   - stage: The stage to run.
    ///   - runner: The runner that does the stage's work.
    ///   - pointerMotion: The mouse motion this frame's input stage collected.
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

    /// Runs the queued console text, passing `runner` the commands the host doesn't handle (`Cbuf_Execute`).
    ///
    /// The host runs `+button` and `-button`, and the commands that open or close the console, the menus and
    /// the chat line. Every other registered command goes to the runner when the console reaches it.
    ///
    /// - Parameters:
    ///   - runner: The runner that runs the commands the host doesn't handle.
    ///   - forwarded: Receives each command passed to `runner`, in order.
    /// - Returns: The console text the commands printed.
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
    ///
    /// - Parameter variables: The variables as the stage left them.
    private mutating func takeAssignments(from variables: ConsoleVariables) {
        for (name, value) in variables.assignments where interpreter.variables.value(named: name) != value {
            interpreter.setVariable(named: name, to: value)
        }
    }

    // MARK: Input

    /// Handles the queued keys and mouse motion: key bindings, typing, escape, and the wheel's weapon change.
    ///
    /// - Parameters:
    ///   - output: Receives console text the keys print.
    ///   - context: What the menus need to know of the game.
    /// - Returns: The mouse motion to give the game, which is zero unless the keys are going to the game.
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

    /// Returns the command that changes weapon for an unbound turn of the mouse wheel.
    ///
    /// With `cl_wheelweapons` on, a turn down picks the next weapon and a turn up the previous one. A binding
    /// on the wheel always wins.
    ///
    /// - Parameters:
    ///   - event: The key event just handled.
    ///   - result: What the keyboard did with it.
    /// - Returns: `impulse 10` for a wheel turn down or `impulse 12` for up, or `nil` when the event isn't a
    ///   wheel press, the key is bound or typed, the keys aren't going to the game, or `cl_wheelweapons` is 0.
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
    ///
    /// - Parameter interpreter: The console to register the commands on.
    private static func registerButtonCommands(on interpreter: inout CommandInterpreter) {
        guard !interpreter.isCommandRegistered("+" + ButtonAction.forward.commandName) else { return }
        for name in HostScreen.commands { interpreter.registerCommand(name) }
        for action in ButtonAction.allCases {
            interpreter.registerCommand("+" + action.commandName)
            interpreter.registerCommand("-" + action.commandName)
        }
    }

    /// Runs `+button` or `-button` and returns its console text, or `nil` for any other command.
    ///
    /// The first argument is the key number; without one the console itself is the key.
    ///
    /// - Parameters:
    ///   - command: The command to run.
    ///   - buttons: The button states to press or release.
    /// - Returns: The console text, or `nil` if `command` isn't a button command.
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
