// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake keys.c (Key_Console, Key_Message, key_lines, history_line) and console.c
// (con_backscroll).
import QuakeCommands

/// The line typed at the console, its 32-line history and how far the console is scrolled back.
struct ConsoleEditor: Sendable {
    /// `MAXCMDLINE`.
    static let lineCapacity = 256
    static let historyCount = 32
    /// `con_totallines - (vid.height >> 3) - 1`: the most the console scrolls back.
    static let maximumBackscroll = (16384 / 38) - (200 >> 3) - 1

    /// `key_lines`: each starts with the `]` prompt.
    private(set) var lines = [[UInt8]](repeating: [UInt8(ascii: "]")], count: historyCount)
    private(set) var editLine = 0
    private var historyLine = 0
    /// `key_linepos`.
    private(set) var position = 1
    private(set) var backscroll = 0

    var currentLine: [UInt8] { lines[editLine] }

    /// Key_Console. Returns the console text it prints: the line, when enter runs it.
    mutating func type(_ key: Key, interpreter: inout CommandInterpreter) -> String {
        switch key {
        case .enter:
            let text = String(decoding: lines[editLine].dropFirst(), as: UTF8.self)
            interpreter.enqueue(text + "\n")
            let printed = String(decoding: lines[editLine], as: UTF8.self) + "\n"
            editLine = (editLine + 1) & (Self.historyCount - 1)
            historyLine = editLine
            lines[editLine] = [UInt8(ascii: "]")]
            position = 1
            return printed
        case .tab:
            complete(interpreter)
        case .backspace, .leftArrow:
            if position > 1 { position -= 1 }
            lines[editLine] = Array(lines[editLine].prefix(position))
        case .upArrow: recall(step: -1)
        case .downArrow: recall(step: 1)
        case .pageUp, .mouseWheelUp: backscroll = min(backscroll + 2, Self.maximumBackscroll)
        case .pageDown, .mouseWheelDown: backscroll = max(backscroll - 2, 0)
        case .home: backscroll = Self.maximumBackscroll
        case .end: backscroll = 0
        default:
            guard (32...127).contains(key.number), position < Self.lineCapacity - 1 else { return "" }
            lines[editLine] = Array(lines[editLine].prefix(position)) + [key.number]
            position += 1
        }
        return ""
    }

    /// Con_ToggleConsole_f empties the line when the console closes.
    mutating func clearLine() {
        lines[editLine] = [UInt8(ascii: "]")]
        position = 1
    }

    // Cmd_CompleteCommand, then Cvar_CompleteVariable: the name and a space replace the line.
    private mutating func complete(_ interpreter: CommandInterpreter) {
        let partial = String(decoding: lines[editLine].prefix(position).dropFirst(), as: UTF8.self)
        guard let name = interpreter.completion(of: partial) else { return }
        lines[editLine] = [UInt8(ascii: "]")] + Array(name.utf8) + [UInt8(ascii: " ")]
        position = lines[editLine].count
    }

    // Up skips back over empty history lines; down returns to an empty line once past the newest.
    private mutating func recall(step: Int) {
        if step > 0, historyLine == editLine { return }
        repeat {
            historyLine = (historyLine + step) & (Self.historyCount - 1)
        } while historyLine != editLine && lines[historyLine].count <= 1
        if historyLine == editLine {
            if step < 0 {
                historyLine = (editLine + 1) & (Self.historyCount - 1)
                lines[editLine] = lines[historyLine]
            } else {
                lines[editLine] = [UInt8(ascii: "]")]
            }
        } else {
            lines[editLine] = lines[historyLine]
        }
        position = lines[editLine].count
    }
}

/// Key_Message: the chat line `messagemode` opens, 31 characters at most.
struct ChatEditor: Sendable {
    static let capacity = 31
    private(set) var text: [UInt8] = []
    var isTeamMessage = false

    /// Returns the command to run when the line is sent, and whether typing is over.
    mutating func type(_ key: Key) -> (command: String?, isFinished: Bool) {
        switch key {
        case .enter:
            defer { text = [] }
            let command = (isTeamMessage ? "say_team \"" : "say \"") + String(decoding: text, as: UTF8.self) + "\"\n"
            return (command, true)
        case .escape:
            text = []
            return (nil, true)
        case .backspace:
            if !text.isEmpty { text.removeLast() }
        default:
            if (32...127).contains(key.number), text.count < Self.capacity { text.append(key.number) }
        }
        return (nil, false)
    }
}
