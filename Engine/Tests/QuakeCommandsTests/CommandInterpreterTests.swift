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

    /// Runs one host frame's worth of commands and returns the forwarded ones and the console text.
    private static func runFrame(_ interpreter: inout CommandInterpreter) -> (
        forwarded: [ConsoleCommand], output: String
    ) {
        var forwarded: [ConsoleCommand] = []
        let output = interpreter.execute { command in
            forwarded.append(command)
            return ""
        }
        return (forwarded, output)
    }

    @Test("Aliases, wait and quoting match the C engine's trace", .tags(.parity))
    func matchesCTrace() throws {
        var interpreter = CommandInterpreter()
        interpreter.registerCommand("refmark")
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

    @Test("echo prints each word with a space; only registered commands are forwarded")
    func echoAndForwarding() {
        var interpreter = CommandInterpreter()
        interpreter.registerCommand("map")
        interpreter.enqueue("echo hello  world\nMAP e1m1\nnosuch thing\n")
        let frame = Self.runFrame(&interpreter)
        #expect(frame.output == "hello world \nUnknown command \"nosuch\"\n")
        #expect(frame.forwarded == [ConsoleCommand(name: "MAP", arguments: ["e1m1"])])
    }

    @Test("A registered command hides an alias of the same name, and an alias hides a variable")
    func lookupOrder() {
        var interpreter = CommandInterpreter()
        interpreter.registerCommand("map")
        interpreter.enqueue("alias map echo alias\nmap\nalias sensitivity echo shadowed\nsensitivity\n")
        let frame = Self.runFrame(&interpreter)
        #expect(frame.forwarded.map(\.name) == ["map"])
        #expect(frame.output == "shadowed \n")
    }

    @Test("Commands cannot be registered twice or over a variable or built-in")
    func registration() {
        var interpreter = CommandInterpreter()
        let results = ["map", "MAP", "sensitivity", "echo"].map { interpreter.registerCommand($0) }
        #expect(results == [true, false, false, false])
    }

    @Test("Variables are case-sensitive and can be queried and assigned")
    func variables() {
        var interpreter = CommandInterpreter()
        interpreter.enqueue("sensitivity\nsensitivity 7.5\nsensitivity\nSensitivity 1\n")
        #expect(
            Self.runFrame(&interpreter).output
                == "\"sensitivity\" is \"3\"\n\"sensitivity\" is \"7.5\"\nUnknown command \"Sensitivity\"\n")
        #expect(interpreter.variables.number(.sensitivity) == 7.5)
    }

    @Test("bind, unbind and their messages follow keys.c")
    func bindings() throws {
        var interpreter = CommandInterpreter()
        interpreter.enqueue(
            "bind W +back\nbind w +forward\nbind space +jump\nbind w\nbind q\nbind a b c\nbind nosuch x\n"
                + "unbind space\nbind space\nunbind\nvolume 0.5\n")
        #expect(
            Self.runFrame(&interpreter).output
                == "\"w\" = \"+forward\"\n\"q\" is not bound\nbind <key> [command] : attach a command to a key\n"
                + "\"nosuch\" isn't a valid key\n\"space\" = \"\"\nunbind <key> : remove commands from a key\n")
        #expect(interpreter.bindings[try #require(Key(name: "w"))] == "+forward")
        #expect(interpreter.bindings[try #require(Key(name: "W"))] == "+back")
    }

    @Test("config.cfg holds bindings then archived variables, and reloads to the same state")
    func configurationRoundTrip() {
        var interpreter = CommandInterpreter()
        interpreter.enqueue("bind w +forward\nbind mouse1 +attack\nbind \";\" \"echo semi\"\nvolume 0.5\n")
        interpreter.enqueue("sensitivity \"4 5\"\nhost_framerate 0.1\nbind q x\nunbind q\n")
        _ = Self.runFrame(&interpreter)
        let saved = interpreter.archivedConfiguration
        #expect(
            saved == """
                bind ";" "echo semi"
                bind "w" "+forward"
                bind "MOUSE1" "+attack"
                bgmvolume "1"
                volume "0.5"
                sensitivity "4 5"

                """)

        var reloaded = CommandInterpreter(scripts: Scripts(files: ["config.cfg": saved]))
        reloaded.enqueue("exec config.cfg\n")
        #expect(Self.runFrame(&reloaded).output == "execing config.cfg\n")
        #expect(reloaded.bindings == interpreter.bindings.withoutEmptyBindings)
        #expect(reloaded.archivedConfiguration == saved)
        #expect(reloaded.variables[.hostFrameRate] == "0", "host_framerate is not archived")
    }

    @Test("exec prints execing, reports missing scripts, and runs the script ahead of later lines")
    func exec() {
        var interpreter = CommandInterpreter(scripts: Scripts(files: ["a.cfg": "echo from a\nexec b.cfg\n"]))
        interpreter.enqueue("exec a.cfg\necho after\nexec\n")
        #expect(
            Self.runFrame(&interpreter).output
                == "execing a.cfg\nfrom a \ncouldn't exec b.cfg\nafter \nexec <filename> : execute a script file\n")
    }

    @Test("stuffcmds runs the launch command line's +commands ahead of later lines")
    func stuffcmds() {
        var interpreter = CommandInterpreter()
        interpreter.launchArguments = ["-game", "test", "+echo", "launch", "-dev"]
        interpreter.enqueue("stuffcmds\necho after\nstuffcmds now\n")
        #expect(
            Self.runFrame(&interpreter).output
                == "launch \nafter \nstuffcmds : execute command line parameters\n")
    }

    @Test("alias stores words with trailing spaces, lists newest first, and matches without case")
    func aliases() {
        var interpreter = CommandInterpreter()
        interpreter.enqueue("alias a1 echo one two\nalias A1 echo upper\nalias\na1\n")
        #expect(
            Self.runFrame(&interpreter).output
                == "Current alias commands:\nA1 : echo upper \n\na1 : echo one two \n\nupper \n")
    }

    @Test("A self-referencing alias stops instead of hanging")
    func runawayAlias() {
        var interpreter = CommandInterpreter()
        interpreter.enqueue("alias loop loop\nloop\necho never\n")
        #expect(Self.runFrame(&interpreter).output == "Stopped recursive command expansion\n")
        #expect(Self.runFrame(&interpreter).output.isEmpty, "The buffer is cleared after runaway expansion")
    }

    @Test("Alias names of 32 bytes or more are rejected")
    func longAliasName() {
        var interpreter = CommandInterpreter()
        let longName = String(repeating: "a", count: 32)
        interpreter.enqueue("alias \(longName) \"echo hi\"\n\(longName)\n")
        #expect(Self.runFrame(&interpreter).output == "Alias name is too long\nUnknown command \"\(longName)\"\n")
    }

    @Test("Inserted text that cannot fit is dropped with WinQuake's overflow message")
    func insertOverflow() {
        let huge = String(repeating: "x", count: CommandBuffer.capacity)
        var interpreter = CommandInterpreter(scripts: Scripts(files: ["huge.cfg": huge]))
        interpreter.enqueue("exec huge.cfg\necho survived\n")
        #expect(
            Self.runFrame(&interpreter).output == "execing huge.cfg\nCbuf_AddText: overflow\nsurvived \n")
    }
}

extension KeyBindings {
    /// The bindings `config.cfg` records: an unbound key is not written, so it reloads as never bound.
    fileprivate var withoutEmptyBindings: KeyBindings {
        var copy = self
        for number in 0..<Key.count {
            let key = Key(number: UInt8(number))
            if copy[key] == "" { copy[key] = nil }
        }
        return copy
    }
}
