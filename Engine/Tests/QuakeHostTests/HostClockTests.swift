// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeCommands
import QuakeHost
import QuakeTestSupport
import Testing

@Suite("Host clock")
struct HostClockTests {
    /// One call to `Host_FilterTime` as recorded from the C engine.
    private struct TraceRow {
        let delta: Float
        let isTimedemo: Bool
        let frameDurationOverride: Float
        let accepted: Bool
        let realTime: Double
        let frameDuration: Double

        init?(_ line: Substring) {
            let columns = line.split(separator: "\t")
            guard columns.count == 7,
                let delta = Float(columns[1]),
                let frameDurationOverride = Float(columns[3]),
                let realTime = Double(columns[5]),
                let frameDuration = Double(columns[6])
            else { return nil }
            self.delta = delta
            self.isTimedemo = columns[2] == "1"
            self.frameDurationOverride = frameDurationOverride
            self.accepted = columns[4] == "1"
            self.realTime = realTime
            self.frameDuration = frameDuration
        }
    }

    @Test("Every call matches the C engine's Host_FilterTime trace", .tags(.parity))
    func matchesCTrace() throws {
        let url = try #require(
            Bundle.module.url(forResource: "host-time", withExtension: "tsv", subdirectory: "Fixtures"))
        let rows = try String(contentsOf: url, encoding: .utf8).split(separator: "\n").dropFirst().map {
            try #require(TraceRow($0))
        }
        #expect(rows.count == 7, "The fixture records seven calls")

        var clock = HostClock()
        for (step, row) in rows.enumerated() {
            let accepted = clock.advance(
                by: row.delta,
                isTimedemo: row.isTimedemo,
                frameDurationOverride: row.frameDurationOverride
            )
            #expect(accepted == row.accepted, "step \(step)")
            #expect(clock.realTime == row.realTime, "step \(step)")
            #expect(clock.frameDuration == row.frameDuration, "step \(step)")
        }
    }

    @Test("Frames are capped at 72 per second and clamped to 100 ms")
    func rateLimits() {
        var clock = HostClock()
        let acceptedAfter10ms = clock.advance(by: 0.01)
        let acceptedAfter20ms = clock.advance(by: 0.01)
        let acceptedAfterStall = clock.advance(by: 5)
        #expect(!acceptedAfter10ms, "10 ms is shorter than one 72 Hz frame")
        #expect(acceptedAfter20ms)
        #expect(acceptedAfterStall)
        #expect(clock.frameDuration == 0.1)
    }

    @Test("Negative and nonfinite deltas are ignored", arguments: [Float(-1), .nan, .infinity])
    func invalidDeltas(delta: Float) {
        var clock = HostClock()
        let accepted = clock.advance(by: delta)
        #expect(!accepted)
        #expect(clock.realTime == 0)
    }
}

/// Inputs on a common 240 Hz timeline. Only how often the display asks for a frame varies.
enum HostReplay {
    struct Result {
        var frames: [HostFrame] = []
        var presentedFrameNumbers: [Int] = []
    }

    static let tickRate = 240

    static let w = Key(number: UInt8(ascii: "w"))

    static func run(displayRate: Int) -> Result {
        var host = GameHost()
        host.interpreter.enqueue("bind w +forward\nalias note \"echo first;wait;echo second\"\nnote\n")
        var result = Result()
        for tick in 1...tickRate {
            switch tick {
            case 12, 16: host.enqueue(.key(.press(w)))
            case 14: host.enqueue(.pointerMotion([3.5, -2]))
            case 15: host.enqueue(.pointerMotion([-1, 5]))
            case 67: host.loseFocus()
            case 104: host.enqueue(.key(.press(w)))
            case 109: host.enqueue(.key(.release(w)))
            default: break
            }
            if let frame = host.advance(by: 1 / Float(tickRate)) { result.frames.append(frame) }
            if tick.isMultiple(of: tickRate / displayRate), let latest = host.latestFrame {
                result.presentedFrameNumbers.append(latest.number)
            }
        }
        return result
    }
}

extension GameHost {
    /// Advances and requires that the clock accepted a frame.
    mutating func requireFrame(after delta: Float, sourceLocation: SourceLocation = #_sourceLocation) throws
        -> HostFrame
    {
        let frame = advance(by: delta)
        return try #require(frame, sourceLocation: sourceLocation)
    }

    mutating func requireFrame(atWallTime time: Double, sourceLocation: SourceLocation = #_sourceLocation) throws
        -> HostFrame
    {
        let frame = advance(toWallTime: time)
        return try #require(frame, sourceLocation: sourceLocation)
    }
}

@Suite("Game host")
struct GameHostTests {
    @Test("Game frames do not depend on the display's refresh rate")
    func replayAtTwoDisplayRates() {
        let slow = HostReplay.run(displayRate: 60)
        let fast = HostReplay.run(displayRate: 120)
        #expect(slow.frames == fast.frames)
        #expect(slow.frames.count == 60)
        #expect(slow.presentedFrameNumbers.count == 60)
        #expect(fast.presentedFrameNumbers.count == 119, "The first 120 Hz refresh comes before any frame")
        #expect(fast.presentedFrameNumbers.last == 60)

        let held = slow.frames.map { $0.heldActions.contains(.forward) }
        // A frame runs every fourth tick, so frame n (index n - 1) reads the input of ticks 4n - 3 to 4n.
        #expect(held.firstIndex(of: true) == 2, "The press at tick 12 lands in frame 3")
        #expect(held[15] && !held[16], "Focus loss at tick 67 releases forward in frame 17")
        #expect(held[25] && held.lastIndex(of: true) == 26, "Pressed at tick 104, released at tick 109")
        #expect(slow.frames.map(\.consoleOutput).joined() == "first \nsecond \n")
        #expect(slow.frames.map(\.pointerMotion).reduce(.zero, +) == [2.5, 3])
    }

    @Test("Stages run in WinQuake's order for each role")
    func stageOrder() throws {
        var host = GameHost()
        var observed: [HostStage] = []
        let frame = host.advance(by: 0.02) { observed.append($0) }
        let local = try #require(frame)
        #expect(
            local.stages == [
                .input, .commands, .networkPoll, .sendClientCommand, .consoleInput, .server, .readServer, .screen,
                .audio,
            ])
        #expect(observed == local.stages)

        host.role.runsLocalServer = false
        let remote = try host.requireFrame(after: 0.02)
        #expect(
            remote.stages == [
                .input, .commands, .networkPoll, .consoleInput, .sendClientCommand, .readServer, .screen, .audio,
            ])

        host.role.isConnected = false
        let disconnected = try host.requireFrame(after: 0.02)
        #expect(!disconnected.stages.contains(.readServer))
    }

    @Test("Game time starts at 1 and advances by each frame's duration")
    func gameTime() throws {
        var host = GameHost()
        let frame = try host.requireFrame(after: 0.05)
        #expect(frame.number == 1)
        #expect(abs(frame.time - (GameHost.startTime + 0.05)) < 1e-6)
    }

    @Test("host_framerate fixes the frame duration")
    func frameDurationOverride() throws {
        var host = GameHost()
        host.interpreter.enqueue("host_framerate 0.05\n")
        _ = try host.requireFrame(after: 0.02)
        let frame = try host.requireFrame(after: 0.02)
        #expect(abs(frame.duration - 0.05) < 1e-6)
    }

    @Test("Losing focus releases held buttons and a long sleep is not simulated")
    func focusLossAndSleep() throws {
        var host = GameHost()
        host.interpreter.enqueue("bind w +forward\n")
        let first = host.advance(toWallTime: 10)
        #expect(first == nil, "The first wall time only starts the clock")
        _ = try host.requireFrame(atWallTime: 10.02)
        host.enqueue(.key(.press(HostReplay.w)))
        let pressedFrame = try host.requireFrame(atWallTime: 10.04)
        #expect(pressedFrame.heldActions == [.forward])

        host.enqueue(.pointerMotion([40, 40]))
        host.loseFocus()
        host.resetWallClock()
        let afterSleep = host.advance(toWallTime: 1000)
        #expect(afterSleep == nil)

        let resumed = try host.requireFrame(atWallTime: 1000.02)
        #expect(resumed.heldActions.isEmpty)
        #expect(resumed.buttons[.forward].phases == [.pressedSinceRead, .releasedSinceRead])
        #expect(abs(resumed.duration - 0.02) < 0.00001)
        #expect(resumed.pointerMotion == .zero)
        #expect(resumed.forwardedCommands.isEmpty)

        host.enqueue(.key(.release(HostReplay.w)))
        let stale = try host.requireFrame(atWallTime: 1000.04)
        #expect(stale.buttons[.forward] == resumed.buttons[.forward], "The late key-up finds nothing to release")
    }

    @Test("Key auto-repeat runs a binding once")
    func autoRepeat() throws {
        var host = GameHost()
        host.interpreter.enqueue("bind space +jump\n")
        _ = try host.requireFrame(after: 0.02)
        host.enqueue(.key(.press(.space)))
        host.enqueue(.key(.press(.space)))
        let frame = try host.requireFrame(after: 0.02)
        #expect(frame.buttons[.jump].keys[0] == 32 && frame.buttons[.jump].keys[1] == nil)
    }

    @Test("A button stays held until every key holding it is released")
    func twoKeysOneButton() throws {
        var host = GameHost()
        host.interpreter.enqueue("bind w +forward\nbind uparrow +forward\n")
        _ = try host.requireFrame(after: 0.02)
        host.enqueue(.key(.press(HostReplay.w)))
        host.enqueue(.key(.press(.upArrow)))
        host.enqueue(.key(.release(HostReplay.w)))
        let oneKeyHeldFrame = try host.requireFrame(after: 0.02)
        #expect(oneKeyHeldFrame.heldActions == [.forward])
        host.enqueue(.key(.release(.upArrow)))
        let releasedFrame = try host.requireFrame(after: 0.02)
        #expect(releasedFrame.heldActions.isEmpty)
    }

    @Test("cl_wheelweapons picks weapons with an unbound wheel, and a wheel binding wins")
    func wheelWeapons() throws {
        var host = GameHost()
        host.interpreter.registerCommand("impulse")
        host.interpreter.registerVariable(ConsoleVariable("cl_wheelweapons", defaultValue: "1", isArchived: true))
        _ = try host.requireFrame(after: 0.02)
        func impulses(_ key: Key) throws -> [String] {
            host.enqueue(.key(KeyEvent(key: key, isPressed: true)))
            host.enqueue(.key(KeyEvent(key: key, isPressed: false)))
            return try host.requireFrame(after: 0.02).forwardedCommands
                .filter { $0.name == "impulse" }.map { $0.arguments.joined(separator: " ") }
        }
        #expect(try impulses(.mouseWheelDown) == ["10"])
        #expect(try impulses(.mouseWheelUp) == ["12"])
        host.interpreter.enqueue("bind mwheelup \"impulse 7\"\n")
        _ = try host.requireFrame(after: 0.02)
        #expect(try impulses(.mouseWheelUp) == ["7"])
        host.interpreter.enqueue("cl_wheelweapons 0\n")
        _ = try host.requireFrame(after: 0.02)
        #expect(try impulses(.mouseWheelDown).isEmpty)
    }
}
