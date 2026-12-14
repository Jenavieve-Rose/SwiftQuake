// SPDX-License-Identifier: GPL-2.0-or-later
// Buffer semantics follow id Software's WinQuake cmd.c (Cbuf_AddText, Cbuf_InsertText, Cbuf_Execute).

/// The console text that is waiting to run, taken out one line at a time.
///
/// Everything the console runs passes through a buffer like this one: what the player types, what a
/// key binding holds, the lines of a script, the expansion of an alias. ``CommandInterpreter`` owns
/// one, adds text to it with ``append(_:)`` and ``prepend(_:)``, and empties it with
/// ``removeNextLine()`` each host frame.
///
/// A line ends at a newline or at a semicolon outside double quotes. The buffer only splits the
/// text into lines; ``CommandTokenizer`` splits a line into words.
///
/// The buffer holds less than ``capacity`` bytes. Text that doesn't fit is refused whole, as
/// WinQuake's `Cbuf_AddText` refuses it.
///
/// ```swift
/// var buffer = CommandBuffer()
/// buffer.append("a;b \"c;d\"\ne\n")
/// while let line = buffer.removeNextLine() {
///     print(line)  // "a", then "b \"c;d\"", then "e"
/// }
/// ```
public struct CommandBuffer: Sendable, Equatable {
    /// The size of WinQuake's command buffer in bytes, which the pending text must stay below.
    ///
    /// WinQuake allocates 8 KB for the command buffer and rejects text that would fill it, so the
    /// most the buffer ever holds is one byte less than this.
    public static let capacity = 8192

    /// The pending text as UTF-8 bytes, with the next line to run at the start.
    private var text: [UInt8] = []

    /// Creates a buffer with no pending text.
    public init() {}

    /// Adds `commands` after the pending text, if they fit.
    ///
    /// This is WinQuake's `Cbuf_AddText`. The buffer adds no line ending of its own, so end the
    /// text with a newline unless more of the same line follows in a later call.
    ///
    /// ```swift
    /// var buffer = CommandBuffer()
    /// buffer.append("bind w +forward\n")
    /// ```
    ///
    /// - Parameter commands: The console text to add: one or more lines, each ended by a newline or
    ///   a semicolon.
    /// - Returns: `true` if the text was added; `false`, with the buffer unchanged, if the pending
    ///   text and `commands` together would reach ``capacity`` bytes.
    @discardableResult
    public mutating func append(_ commands: String) -> Bool {
        guard fits(commands) else { return false }
        text.append(contentsOf: commands.utf8)
        return true
    }

    /// Adds `commands` before the pending text, if they fit.
    ///
    /// This is WinQuake's `Cbuf_InsertText`, which `exec` and aliases use so that a script or an
    /// expansion runs before the lines that follow the command that named it.
    ///
    /// ```swift
    /// var buffer = CommandBuffer()
    /// buffer.append("second\n")
    /// buffer.prepend("first\n")
    /// // The buffer now gives "first", then "second".
    /// ```
    ///
    /// - Parameter commands: The console text to add. End it with a newline, or its last line joins
    ///   the first pending line.
    /// - Returns: `true` if the text was added; `false`, with the buffer unchanged, if the pending
    ///   text and `commands` together would reach ``capacity`` bytes.
    @discardableResult
    public mutating func prepend(_ commands: String) -> Bool {
        guard fits(commands) else { return false }
        text.insert(contentsOf: commands.utf8, at: 0)
        return true
    }

    /// Discards all the pending text.
    public mutating func removeAll() {
        text.removeAll()
    }

    /// Removes and returns the next line of the pending text; returns `nil` if nothing is pending.
    ///
    /// The line runs up to the first newline, or the first semicolon that isn't between double
    /// quotes, or the end of the text when there is neither. The newline or semicolon is removed
    /// with the line but isn't part of the result. A newline ends the line even inside quotes, and
    /// each call starts outside quotes, as each line does in WinQuake's `Cbuf_Execute`.
    ///
    /// - Returns: The line without its line ending, which is an empty string for a blank line, or
    ///   `nil` when the buffer is empty.
    public mutating func removeNextLine() -> String? {
        guard !text.isEmpty else { return nil }
        var isInsideQuotes = false
        let terminator = text.firstIndex { byte in
            if byte == UInt8(ascii: "\"") { isInsideQuotes.toggle() }
            return byte == UInt8(ascii: "\n") || (!isInsideQuotes && byte == UInt8(ascii: ";"))
        }
        let lineEnd = terminator ?? text.endIndex
        let line = String(decoding: text[..<lineEnd], as: UTF8.self)
        text.removeSubrange(..<min(lineEnd + 1, text.endIndex))
        return line
    }

    /// Returns `true` if `commands` can be added without the buffer reaching ``capacity``;
    /// otherwise, `false`.
    ///
    /// - Parameter commands: The text a caller wants to add.
    /// - Returns: `true` if the pending bytes and the UTF-8 bytes of `commands` total less than
    ///   ``capacity``; otherwise, `false`.
    private func fits(_ commands: String) -> Bool {
        text.count + commands.utf8.count < Self.capacity
    }
}
