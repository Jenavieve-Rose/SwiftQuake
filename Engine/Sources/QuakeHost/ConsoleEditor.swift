// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake keys.c (Key_Console, Key_Message, key_lines, history_line) and console.c
// (con_backscroll).
import QuakeCommands

/// The line typed at the console, its 32-line history and how far the console is scrolled back.
///
/// ``HostScreen`` owns one editor and gives it every key typed while the console has the keyboard. The
/// editor follows WinQuake's `Key_Console` (`keys.c`): the lines are a ring of ``historyCount`` entries,
/// ``editLine`` is the one being typed, and enter moves on to the next entry so the old lines become the
/// history that the up and down arrows recall. Every line starts with the `]` prompt, so a line of one
/// byte is empty.
///
/// The editor holds only what is typed. The text the console has printed belongs to the client, and
/// ``backscroll`` says how far up that text the player has scrolled.
///
/// ```swift
/// var console = ConsoleEditor()
/// for key in "echo hello".utf8.map({ Key(number: $0) }) + [.enter] {
///     output += console.type(key, interpreter: &interpreter)
/// }
/// // output is "]echo hello\n", and the interpreter has "echo hello\n" queued.
/// ```
struct ConsoleEditor: Sendable {
    /// The size of WinQuake's line buffer in bytes (`MAXCMDLINE`).
    ///
    /// A line holds at most 254 typed characters after its prompt, which leaves the last byte for the
    /// terminator the C buffer needs.
    static let lineCapacity = 256

    /// The number of lines the editor keeps, counting the one being typed.
    ///
    /// The count is a power of two, because the editor wraps a line's index with a bit mask.
    static let historyCount = 32

    /// The most lines the console scrolls back.
    ///
    /// This is WinQuake's `con_totallines - (vid.height >> 3) - 1` for a console of 16384 characters in
    /// lines of 38, on a screen 200 pixels high.
    static let maximumBackscroll = (16384 / 38) - (200 >> 3) - 1

    /// The line being typed and the lines entered before it, as a ring (`key_lines`).
    ///
    /// Each line is bytes in Quake's character set and starts with the `]` prompt.
    private(set) var lines = [[UInt8]](repeating: [UInt8(ascii: "]")], count: historyCount)

    /// The index in ``lines`` of the line being typed (`edit_line`).
    private(set) var editLine = 0

    /// The index in ``lines`` of the line the arrows last recalled (`history_line`).
    ///
    /// It equals ``editLine`` when no older line is recalled.
    private var historyLine = 0

    /// The cursor's index in the line being typed (`key_linepos`).
    ///
    /// The prompt is at index 0, so 1 is the start of the typed text.
    private(set) var position = 1

    /// The number of lines the console's text is scrolled back, from 0 to ``maximumBackscroll``
    /// (`con_backscroll`).
    private(set) var backscroll = 0

    /// The line being typed, with its `]` prompt.
    var currentLine: [UInt8] { lines[editLine] }

    /// Applies a key typed at the console, and returns the console text it prints.
    ///
    /// This is `Key_Console`:
    ///
    /// - Enter queues the line, without its prompt, on `interpreter` and starts a new line.
    /// - Tab completes a command or variable name.
    /// - Backspace and the left arrow both delete the character before the cursor.
    /// - The up and down arrows recall older and newer lines.
    /// - Page up, page down and the mouse wheel scroll the console's text two lines at a time; home
    ///   scrolls to the oldest text and end to the newest.
    /// - A printable character, 32 to 127, is added at the cursor while the line has room.
    ///
    /// Any other key is ignored.
    ///
    /// - Parameters:
    ///   - key: The key, already shifted, so a capital letter arrives as its own character.
    ///   - interpreter: The console that runs the entered line and knows the names to complete.
    /// - Returns: The line with its prompt and a newline when enter runs it; otherwise, an empty string.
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

    /// Empties the line being typed and puts the cursor after the prompt.
    ///
    /// `Con_ToggleConsole_f` does this when the console closes. The history is kept.
    mutating func clearLine() {
        lines[editLine] = [UInt8(ascii: "]")]
        position = 1
    }

    /// Replaces the line with the command or variable name that the text before the cursor begins.
    ///
    /// WinQuake asks `Cmd_CompleteCommand`, then `Cvar_CompleteVariable`. The name and a space replace
    /// the line, and the cursor goes to the end. Nothing changes when no name matches.
    ///
    /// - Parameter interpreter: The console whose commands and variables are searched.
    private mutating func complete(_ interpreter: CommandInterpreter) {
        let partial = String(decoding: lines[editLine].prefix(position).dropFirst(), as: UTF8.self)
        guard let name = interpreter.completion(of: partial) else { return }
        lines[editLine] = [UInt8(ascii: "]")] + Array(name.utf8) + [UInt8(ascii: " ")]
        position = lines[editLine].count
    }

    /// Copies an older or newer line of the history into the line being typed.
    ///
    /// Up skips back over empty history lines; down returns to an empty line once past the newest.
    /// Going up with nothing left to recall copies the oldest entry of the ring, which is empty until
    /// 31 lines have been entered. Going down when no line is recalled does nothing. The cursor ends
    /// after the last character.
    ///
    /// - Parameter step: -1 for the up arrow, towards older lines, or 1 for the down arrow.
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

/// The chat line that `messagemode` opens, 31 characters at most.
///
/// ``HostScreen`` owns one editor and gives it every key typed while the chat line has the keyboard. It
/// follows WinQuake's `Key_Message` (`keys.c`): enter sends what was typed as a `say` command, escape
/// throws it away, and either one ends the typing.
///
/// ```swift
/// let (command, isFinished) = chat.type(key)
/// if let command { interpreter.enqueue(command) }
/// if isFinished { destination = .game }
/// ```
struct ChatEditor: Sendable {
    /// The most characters a message holds.
    static let capacity = 31

    /// The message typed so far, as bytes in Quake's character set, without the `say:` label.
    private(set) var text: [UInt8] = []

    /// A Boolean value that indicates whether the message goes to the player's team only.
    ///
    /// `messagemode2` sets it, and the line is then sent with `say_team` instead of `say`.
    var isTeamMessage = false

    /// Applies a key typed at the chat line, and returns the command to run and whether typing is over.
    ///
    /// Enter builds `say "text"` or `say_team "text"` and empties the line; escape empties it without
    /// sending. Backspace deletes the last character, and a printable character, 32 to 127, is added
    /// while the message is shorter than ``capacity``. Any other key is ignored.
    ///
    /// - Parameter key: The key, already shifted.
    /// - Returns: The command to queue on the console, or `nil` unless enter was pressed, and `true` in
    ///   `isFinished` when enter or escape ended the typing.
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
