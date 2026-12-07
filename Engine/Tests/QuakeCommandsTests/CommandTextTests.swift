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

    @Test("Button commands carry their key code")
    func buttonCommands() throws {
        let press = try #require(ConsoleCommand(words: ["+forward", "119"]))
        #expect(press.isButtonPress && !press.isButtonRelease)
        #expect(press.buttonName == "forward")
        #expect(ConsoleCommand(words: ["-attack"])?.isButtonRelease == true)
        #expect(ConsoleCommand(words: ["+"])?.buttonName == nil)
        #expect(ConsoleCommand(words: []) == nil)
    }

    @Test("Leading numbers parse like atof")
    func variableNumbers() {
        var variables = ConsoleVariables()
        variables.set(.sensitivity, to: "4.5abc")
        #expect(variables.number(.sensitivity) == 4.5)
        variables.set(.sensitivity, to: "junk")
        #expect(variables.number(.sensitivity) == 0)
        let assignedUnknown = variables.set("not_registered", to: "1")
        #expect(!assignedUnknown)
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
