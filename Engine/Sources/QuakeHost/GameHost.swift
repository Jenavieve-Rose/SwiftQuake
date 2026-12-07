// SPDX-License-Identifier: GPL-2.0-or-later
// Frame flow follows id Software's WinQuake host.c (_Host_Frame) and keys.c (Key_Event).
import QuakeCommands
import QuakeFoundation

/// Runs the host loop: filters wall time into game frames, turns key presses into bound
/// commands, executes console text, and reports what each frame did.
///
/// The host has no knowledge of the server, client or renderer. The caller runs those from
/// the stage handler passed to `advance`, which sees the stages in WinQuake's order.
public struct GameHost: Sendable {
    /// Game time when the first frame starts. WinQuake starts `host_time` at 1.
    public static let startTime = 1.0

    public var interpreter: CommandInterpreter
    public var role = HostRole()
    public var isTimedemo = false

    public private(set) var clock = HostClock()
    public private(set) var latestFrame: HostFrame?

    private var gameTime = Self.startTime
    private var lastWallTime: Double?
    private var pendingEvents: [InputEvent] = []
    /// The binding each held key ran when it went down, so its release runs the matching `-button`.
    private var bindingsOfPressedKeys: [Int: String] = [:]
    private var buttons = ButtonStates()

    public init(interpreter: CommandInterpreter = CommandInterpreter()) {
        self.interpreter = interpreter
    }

    /// Queues `exec quake.rc` ahead of everything else, the way WinQuake starts a game.
    public mutating func start(scripts: any ScriptSource, launchCommands: String = "") {
        interpreter.scripts = scripts
        interpreter.launchCommands = launchCommands
        interpreter.enqueueFirst("exec quake.rc\n")
    }

    public mutating func enqueue(_ event: InputEvent) {
        pendingEvents.append(event)
    }

    /// Releases every held key as the window loses focus, so no movement sticks on return.
    ///
    /// Queued input is dropped. A held `+button` key gets its `-button` command, and any
    /// `+button` it already queued is ignored until that key is pressed again.
    public mutating func loseFocus() {
        pendingEvents.removeAll()
        for (keyCode, binding) in bindingsOfPressedKeys.sorted(by: { $0.key < $1.key }) {
            guard let releaseCommand = Self.releaseCommand(for: binding, keyCode: keyCode) else { continue }
            interpreter.enqueue(releaseCommand)
            buttons.cancel(key: keyCode)
        }
        buttons.releaseAll()
        bindingsOfPressedKeys.removeAll()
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
        let durationOverride = interpreter.variables.number(.hostFrameRate)
        guard clock.advance(by: delta, isTimedemo: isTimedemo, frameDurationOverride: durationOverride) else {
            return nil
        }

        var pointerMotion = SIMD2<Double>.zero
        var forwardedCommands: [ConsoleCommand] = []
        var consoleOutput: [String] = []
        let stages = role.stages

        for stage in stages {
            switch stage {
            case .input:
                pointerMotion = processPendingEvents()
            case .commands:
                consoleOutput = interpreter.execute { forwardedCommands.append($0) }
                for command in forwardedCommands { trackButton(command) }
            case .server:
                gameTime += clock.frameDuration
            case .sendClientCommand where !role.runsLocalServer:
                gameTime += clock.frameDuration
            default:
                break
            }
            handleStage(stage)
        }

        let frame = HostFrame(
            number: (latestFrame?.number ?? 0) + 1,
            time: gameTime,
            duration: clock.frameDuration,
            pointerMotion: pointerMotion,
            heldButtons: buttons.heldButtons,
            forwardedCommands: forwardedCommands,
            consoleOutput: consoleOutput,
            stages: stages
        )
        latestFrame = frame
        return frame
    }

    // MARK: Input

    private mutating func processPendingEvents() -> SIMD2<Double> {
        var motion = SIMD2<Double>.zero
        for event in pendingEvents {
            switch event {
            case .key(let key): handle(key)
            case .pointerMotion(let delta): motion += delta
            }
        }
        pendingEvents.removeAll(keepingCapacity: true)
        return motion
    }

    private mutating func handle(_ key: KeyEvent) {
        if key.isPressed {
            // Auto-repeat sends more presses while a key is held. Only the first one counts.
            guard bindingsOfPressedKeys[key.code] == nil else { return }
            let binding = interpreter.bindings[key.name] ?? ""
            bindingsOfPressedKeys[key.code] = binding
            buttons.keyWasPressedAgain(key.code)
            guard !binding.isEmpty else { return }
            // A `+button` binding carries the key code, so the release can be matched to this key.
            interpreter.enqueue(binding.hasPrefix("+") ? "\(binding) \(key.code)\n" : "\(binding)\n")
        } else if let binding = bindingsOfPressedKeys.removeValue(forKey: key.code),
            let releaseCommand = Self.releaseCommand(for: binding, keyCode: key.code)
        {
            interpreter.enqueue(releaseCommand)
        }
    }

    private mutating func trackButton(_ command: ConsoleCommand) {
        guard let button = command.buttonName else { return }
        let keyCode = command.arguments.first.flatMap { Int($0) }
        if command.isButtonPress {
            buttons.press(button, byKey: keyCode)
        } else {
            buttons.release(button, byKey: keyCode)
        }
    }

    private static func releaseCommand(for binding: String, keyCode: Int) -> String? {
        guard binding.hasPrefix("+") else { return nil }
        return "-\(binding.dropFirst()) \(keyCode)\n"
    }
}
