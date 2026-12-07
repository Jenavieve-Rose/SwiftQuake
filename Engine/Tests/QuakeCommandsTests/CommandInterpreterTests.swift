// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeCommands
import QuakeFoundation
import QuakeTestSupport
import Testing

@Suite("Command interpreter")
struct CommandInterpreterTests {
    private struct Scripts: ScriptSource {
        let files: [String: String]
        func script(named name: String) -> String? { files[name] }
    }

    private static func fixture(_ name: String) throws -> String {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
        return try String(contentsOf: url, encoding: .utf8)
    }

    /// Runs one host frame's worth of commands and returns the forwarded ones.
    private static func runFrame(_ interpreter: inout CommandInterpreter) -> (
        forwarded: [ConsoleCommand], output: [String]
    ) {
        var forwarded: [ConsoleCommand] = []
        let output = interpreter.execute { forwarded.append($0) }
        return (forwarded, output)
    }

    @Test("Aliases, wait and quoting match the C engine's trace", .tags(.parity))
    func matchesCTrace() throws {
        var interpreter = CommandInterpreter()
        interpreter.enqueueFirst(
            "refmark first;alias qref \"refmark middle;wait;refmark resumed\"\nqref\nrefmark \"last;quoted\"\nwait\n"
        )
        var trace: [String] = []
        for frame in 0..<2 {
            if frame > 0 { trace.append("-- next host frame --") }
            let forwarded = Self.runFrame(&interpreter).forwarded
            trace += forwarded.map { $0.arguments.joined(separator: "|") }
        }
        #expect(trace.joined(separator: "\n") + "\n" == (try Self.fixture("commands.txt")))
    }

    @Test("echo prints and unknown commands are forwarded")
    func echoAndForwarding() {
        var interpreter = CommandInterpreter()
        interpreter.enqueue("echo hello  world\nmap e1m1\n")
        let frame = Self.runFrame(&interpreter)
        #expect(frame.output == ["hello world"])
        #expect(frame.forwarded == [ConsoleCommand(name: "map", arguments: ["e1m1"])])
    }

    @Test("Variables can be queried and assigned")
    func variables() {
        var interpreter = CommandInterpreter()
        interpreter.enqueue("sensitivity\nsensitivity 7.5\nsensitivity\n")
        #expect(Self.runFrame(&interpreter).output == ["\"sensitivity\" is \"3\"", "\"sensitivity\" is \"7.5\""])
        #expect(interpreter.variables.number(.sensitivity) == 7.5)
    }

    @Test("Bindings are case-insensitive and archived in sorted order")
    func bindings() {
        var interpreter = CommandInterpreter()
        interpreter.enqueue("bind W +forward\nbind space +jump\nbind w\nunbind space\nvolume 0.5\n")
        #expect(Self.runFrame(&interpreter).output == ["+forward"])
        #expect(interpreter.bindings["w"] == "+forward")
        #expect(interpreter.bindings["space"] == nil)
        #expect(interpreter.archivedConfiguration.contains("bind \"w\" \"+forward\""))
        #expect(interpreter.archivedConfiguration.contains("volume \"0.5\""))
        #expect(interpreter.archivedConfiguration.hasPrefix("unbindall\n"))
    }

    @Test("exec reads scripts and reports missing ones")
    func exec() {
        var interpreter = CommandInterpreter(scripts: Scripts(files: ["a.cfg": "echo from a\nexec b.cfg\n"]))
        interpreter.enqueue("exec a.cfg\n")
        #expect(Self.runFrame(&interpreter).output == ["from a", "Cannot load b.cfg"])
    }

    @Test("stuffcmds runs launch commands ahead of later lines")
    func stuffcmds() {
        var interpreter = CommandInterpreter()
        interpreter.launchCommands = "echo launch\n"
        interpreter.enqueue("stuffcmds\necho after\n")
        #expect(Self.runFrame(&interpreter).output == ["launch", "after"])
    }

    @Test("A self-referencing alias stops instead of hanging")
    func runawayAlias() {
        var interpreter = CommandInterpreter()
        interpreter.enqueue("alias loop loop\nloop\necho never\n")
        let output = Self.runFrame(&interpreter).output
        #expect(output == ["Stopped recursive command expansion"])
        #expect(Self.runFrame(&interpreter).output.isEmpty, "The buffer is cleared after runaway expansion")
    }

    @Test("Alias names of 32 bytes or more are rejected")
    func longAliasName() {
        var interpreter = CommandInterpreter()
        let longName = String(repeating: "a", count: 32)
        interpreter.enqueue("alias \(longName) \"echo hi\"\n\(longName)\n")
        let frame = Self.runFrame(&interpreter)
        #expect(frame.output == ["Alias name is too long"])
        #expect(frame.forwarded.map(\.name) == [longName], "The rejected alias is an unknown command")
    }
}
