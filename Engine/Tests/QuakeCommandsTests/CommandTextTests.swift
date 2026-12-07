// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeCommands
import Testing

@Suite("Command text")
struct CommandTextTests {
    private static func drain(_ buffer: inout CommandBuffer) -> [String] {
        var lines: [String] = []
        while let line = buffer.removeNextLine() { lines.append(line) }
        return lines
    }

    @Test(
        "Tokenizer splits words like Cmd_TokenizeString",
        arguments: [
            ("echo {a:b} \"x y\" // tail", ["echo", "{", "a", ":", "b", "}", "x y"]),
            ("  bind\tw   +forward  ", ["bind", "w", "+forward"]),
            ("say \"unterminated", ["say", "unterminated"]),
            ("// only a comment", []),
            ("map(e1m1)", ["map", "(", "e1m1", ")"]),
            ("echo café au lait", ["echo", "caf", "au", "lait"]),
            ("echo \"quoted café\" 'q'", ["echo", "quoted café", "'", "q", "'"]),
            ("bind \"\" x", ["bind", "", "x"]),
        ]
    )
    func tokenizer(line: String, expected: [String]) {
        #expect(CommandTokenizer.words(in: line) == expected)
    }

    @Test("Tokenizer keeps at most 80 words")
    func wordLimit() {
        let line = Array(repeating: "w", count: 100).joined(separator: " ")
        #expect(CommandTokenizer.words(in: line).count == CommandTokenizer.maximumWordCount)
    }

    @Test("Lines split at newlines and unquoted semicolons")
    func bufferLines() {
        var buffer = CommandBuffer()
        let accepted = buffer.append("a;b \"c;d\"\ne\n")
        #expect(accepted)
        #expect(Self.drain(&buffer) == ["a", "b \"c;d\"", "e"])
    }

    @Test("prepend runs before text already queued")
    func bufferPrepend() {
        var buffer = CommandBuffer()
        buffer.append("second\n")
        buffer.prepend("first\n")
        #expect(Self.drain(&buffer) == ["first", "second"])
    }

    @Test("Text that would fill the buffer is refused whole")
    func bufferCapacity() {
        var buffer = CommandBuffer()
        let oversized = buffer.append(String(repeating: "x", count: CommandBuffer.capacity))
        #expect(!oversized)
        #expect(Self.drain(&buffer).isEmpty)
        let largestAccepted = buffer.append(String(repeating: "x", count: CommandBuffer.capacity - 1))
        #expect(largestAccepted)
    }

    @Test("Commands are parsed from words")
    func commands() throws {
        let command = try #require(ConsoleCommand(words: ["+forward", "119"]))
        #expect(command.name == "+forward" && command.arguments == ["119"])
        #expect(command.description == "+forward 119")
        #expect(ConsoleCommand(words: []) == nil)
    }

    @Test("Variables keep registration order and archive newest first, like cvar.c's list")
    func variableOrder() {
        var variables = ConsoleVariables()
        let registered = variables.register(ConsoleVariable("crosshair", defaultValue: "0", isArchived: true))
        let duplicate = variables.register(ConsoleVariable("crosshair", defaultValue: "1"))
        #expect(registered && !duplicate)
        variables.set(.sensitivity, to: "0x10")
        #expect(variables.number(.sensitivity) == 16)
        #expect(
            variables.archivedAssignments == [
                "crosshair \"0\"", "bgmvolume \"1\"", "volume \"0.7\"", "sensitivity \"0x10\"",
            ])
        let assignedUnknown = variables.set("not_registered", to: "1")
        #expect(!assignedUnknown)
    }

    @Test(
        "Key names read like Key_StringToKeynum",
        arguments: [
            ("w", 119), ("W", 87), ("space", 32), ("SPACE", 32), ("uparrow", 128), ("f12", 146), ("mouse1", 200),
            ("JOY4", 206), ("aux32", 238), ("mwheeldown", 240), ("pause", 255), ("semicolon", 59), ("!", 33),
        ]
    )
    func keyNames(name: String, number: Int) {
        #expect(Key(name: name)?.number == UInt8(number))
    }

    @Test("Unknown key names are refused, and every key has a printed name")
    func keyNameEdges() {
        #expect(Key(name: "nosuchkey") == nil)
        #expect(Key(name: "") == nil)
        #expect(Key.space.name == "SPACE")
        #expect(Key(number: 119).name == "w")
        #expect(Key(number: 1).name == "<UNKNOWN KEYNUM>")
        #expect(Key.function(1) == Key(name: "F1") && Key.function(13) == nil)
        #expect(Key(number: UInt8(ascii: "1")).shifted == Key(number: UInt8(ascii: "!")))
        #expect(Key(number: UInt8(ascii: "q")).shifted == Key(number: UInt8(ascii: "Q")))
        #expect(Key.enter.shifted == .enter)
    }

    @Test("Bindings write in key-number order and skip unbound keys")
    func bindingArchive() throws {
        var bindings = KeyBindings()
        bindings.bind(.space, to: "+jump")
        bindings.bind(try #require(Key(name: "w")), to: "+forward")
        bindings.bind(.mouse1, to: "+attack")
        bindings.bind(.enter, to: "x")
        bindings.unbind(.enter)
        #expect(
            bindings.archivedLines == [
                "bind \"SPACE\" \"+jump\"", "bind \"w\" \"+forward\"", "bind \"MOUSE1\" \"+attack\"",
            ])
        bindings.unbindAll()
        #expect(bindings[.space] == "" && bindings[.tab] == nil)
    }

    @Test(
        "stuffcmds takes each +command up to the next + or -",
        arguments: [
            (["-game", "test", "+map", "e1m1", "-dev"], "map e1m1 \n"),
            (["+echo", "big-ish", "+bind", "x", "+jump"], "echo big\nbind x \njump\n"),
            (["+"], "\n"),
            (["-nosound"], ""),
            ([], ""),
        ]
    )
    func launchCommands(arguments: [String], expected: String) {
        #expect(CommandInterpreter.launchCommands(fromArguments: arguments) == expected)
    }
}

@Suite("Console line editor")
struct ConsoleLineEditorTests {
    @Test("Editing, scrolling prompt and history")
    func editingAndHistory() {
        var editor = ConsoleLineEditor()
        editor.insert("bind w +frward")
        editor.moveCursor(by: -5)
        editor.insert("o")
        #expect(editor.line == "bind w +forward")
        #expect(editor.prompt(columns: 8) == "] w +fo_")
        let submitted = editor.submit()
        #expect(submitted == "bind w +forward")
        #expect(editor.line.isEmpty)

        editor.insert("draft")
        editor.recallPreviousCommand()
        #expect(editor.line == "bind w +forward")
        editor.recallNextCommand()
        #expect(editor.line == "draft")

        editor.deleteBackward()
        editor.moveCursor(by: -1)
        editor.deleteForward()
        #expect(editor.line == "dra")
    }

    @Test("Only printable ASCII is accepted, up to 255 characters")
    func inputLimits() {
        var editor = ConsoleLineEditor()
        editor.insert("a\tb\u{7f}cé")
        #expect(editor.line == "abc")
        editor.insert(String(repeating: "x", count: 300))
        #expect(editor.line.count == ConsoleLineEditor.maximumLineLength)
    }

    @Test("History drops repeats and keeps the newest 64 entries")
    func historyLimits() {
        var editor = ConsoleLineEditor()
        for index in 0..<70 {
            editor.insert("cmd \(index)")
            _ = editor.submit()
            editor.insert("cmd \(index)")
            _ = editor.submit()
        }
        for _ in 0..<100 { editor.recallPreviousCommand() }
        #expect(editor.line == "cmd 6")
    }
}
