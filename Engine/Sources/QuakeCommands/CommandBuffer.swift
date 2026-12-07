// SPDX-License-Identifier: GPL-2.0-or-later
// Buffer semantics follow id Software's WinQuake cmd.c (Cbuf_AddText, Cbuf_InsertText, Cbuf_Execute).

/// Pending console text, executed one line at a time.
///
/// A line ends at a newline or at a semicolon outside double quotes.
public struct CommandBuffer: Sendable, Equatable {
    /// WinQuake allocates 8 KB for the command buffer and rejects text that would fill it.
    public static let capacity = 8192

    private var text: [UInt8] = []

    public init() {}

    public var isEmpty: Bool { text.isEmpty }

    /// Adds commands after the pending text. Returns `false`, leaving the buffer unchanged, when they do not fit.
    @discardableResult
    public mutating func append(_ commands: String) -> Bool {
        guard fits(commands) else { return false }
        text.append(contentsOf: commands.utf8)
        return true
    }

    /// Adds commands before the pending text, as `exec` and aliases do.
    @discardableResult
    public mutating func prepend(_ commands: String) -> Bool {
        guard fits(commands) else { return false }
        text.insert(contentsOf: commands.utf8, at: 0)
        return true
    }

    public mutating func removeAll() {
        text.removeAll()
    }

    /// Removes and returns the next complete line, or `nil` when nothing is pending.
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

    private func fits(_ commands: String) -> Bool {
        text.count + commands.utf8.count < Self.capacity
    }
}
