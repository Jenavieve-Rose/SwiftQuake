// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeCommands
import QuakeFoundation
import QuakeHost
import QuakeTestSupport
import Testing

/// Replays `console-steps.txt` through the host and compares everything printed, every button and four
/// variables with `console.txt`, captured from the C engine by `Reference/capture.c`.
@Suite("Console trace")
struct ConsoleTraceTests {
    private struct Scripts: ScriptSource {
        let files: [String: String]
        func script(named name: String) -> String? { files[name] }
    }

    private static func fixture(_ name: String) throws -> String {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
        return try String(contentsOf: url, encoding: .utf8)
    }

    private static let tracedVariables: [ConsoleVariable] = [.hostFrameRate, .sensitivity, .soundVolume, .musicVolume]

    @Test("Console, bindings and buttons match the C engine's trace", .tags(.parity))
    func matchesCTrace() throws {
        var host = GameHost(
            interpreter: CommandInterpreter(scripts: Scripts(files: ["reftrace.cfg": try Self.fixture("reftrace.cfg")]))
        )
        var trace = ""
        var frameNumber = 0
        for line in try Self.fixture("console-steps.txt").split(separator: "\n", omittingEmptySubsequences: false) {
            if line.isEmpty || line.hasPrefix("#") { continue }
            let words = line.split(separator: " ", maxSplits: 1).map(String.init)
            switch words[0] {
            case "text":
                host.interpreter.enqueue(words[1] + "\n")
            case "args":
                host.interpreter.launchArguments =
                    words.count > 1 ? words[1].split(separator: " ").map(String.init) : []
            case "key":
                let parts = words[1].split(separator: " ")
                let key = Key(number: try #require(UInt8(parts[0])))
                host.enqueue(.key(KeyEvent(key: key, isPressed: parts[1] == "down")))
            case "frame":
                let accepted = host.advance(by: 0.1)
                let frame = try #require(accepted)
                frameNumber += 1
                trace += frame.consoleOutput + Self.state(of: frame, number: frameNumber, host: host)
            default:
                Issue.record("Unknown step \(line)")
            }
        }
        let expected = try Self.fixture("console.txt")
        #expect(trace == expected)
        if trace != expected { Self.reportFirstDifference(trace, expected) }
    }

    private static func state(of frame: HostFrame, number: Int, host: GameHost) -> String {
        var lines = ["-- frame \(number)"]
        for action in ButtonAction.allCases {
            let button = frame.buttons[action]
            let keys = (0..<2).map { button.keys[$0] ?? 0 }
            guard button.phases.rawValue != 0 || keys != [0, 0] else { continue }
            lines.append("button \(action.commandName) \(button.phases.rawValue) \(keys[0]) \(keys[1])")
        }
        for variable in tracedVariables {
            let value = host.interpreter.variables.number(variable)
            lines.append("value \(variable.name) \(String(format: "%.9g", Double(value)))")
        }
        return lines.map { $0 + "\n" }.joined()
    }

    private static func reportFirstDifference(_ actual: String, _ expected: String) {
        let actualLines = actual.split(separator: "\n", omittingEmptySubsequences: false)
        let expectedLines = expected.split(separator: "\n", omittingEmptySubsequences: false)
        for (index, pair) in zip(actualLines, expectedLines).enumerated() where pair.0 != pair.1 {
            Issue.record("Line \(index + 1): Swift \"\(pair.0)\", C \"\(pair.1)\"")
            return
        }
        Issue.record("Swift has \(actualLines.count) lines, C has \(expectedLines.count)")
    }
}
