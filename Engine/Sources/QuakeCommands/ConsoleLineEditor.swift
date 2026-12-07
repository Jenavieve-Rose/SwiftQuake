// SPDX-License-Identifier: GPL-2.0-or-later
// Editing keys follow id Software's WinQuake keys.c (Key_Console).

/// The console's single input line with a cursor and command history.
///
/// Only printable ASCII is accepted, matching the original console font.
public struct ConsoleLineEditor: Sendable, Equatable {
    public static let maximumLineLength = 255
    public static let historyCapacity = 64

    private var characters: [UInt8] = []
    private var cursor = 0
    private var history: [String] = []
    private var historyPosition = 0
    private var unsubmittedDraft = ""

    public init() {}

    public var line: String { String(decoding: characters, as: UTF8.self) }

    /// The visible prompt `]text_more` for a console `columns` characters wide, scrolled to keep the cursor in view.
    public func prompt(columns: Int) -> String {
        let visibleWidth = max(0, columns - 2)
        let start = max(0, cursor - visibleWidth)
        let end = min(characters.count, start + visibleWidth)
        let beforeCursor = String(decoding: characters[start..<cursor], as: UTF8.self)
        let afterCursor = String(decoding: characters[cursor..<end], as: UTF8.self)
        return "]" + beforeCursor + "_" + afterCursor
    }

    public mutating func insert(_ text: String) {
        let printable = text.utf8.filter { (0x20...0x7e).contains($0) }
        let accepted = printable.prefix(Self.maximumLineLength - characters.count)
        characters.insert(contentsOf: accepted, at: cursor)
        cursor += accepted.count
    }

    public mutating func moveCursor(by offset: Int) {
        cursor = min(max(cursor + offset, 0), characters.count)
    }

    public mutating func deleteBackward() {
        guard cursor > 0 else { return }
        cursor -= 1
        characters.remove(at: cursor)
    }

    public mutating func deleteForward() {
        guard cursor < characters.count else { return }
        characters.remove(at: cursor)
    }

    public mutating func recallPreviousCommand() {
        recall(offset: -1)
    }

    public mutating func recallNextCommand() {
        recall(offset: 1)
    }

    /// Clears the line and returns it, adding it to history unless it repeats the last entry.
    public mutating func submit() -> String {
        let submitted = line
        if !submitted.isEmpty, history.last != submitted {
            history.append(submitted)
            if history.count > Self.historyCapacity { history.removeFirst() }
        }
        historyPosition = history.count
        characters.removeAll()
        unsubmittedDraft = ""
        cursor = 0
        return submitted
    }

    private mutating func recall(offset: Int) {
        if historyPosition == history.count { unsubmittedDraft = line }
        historyPosition = min(max(historyPosition + offset, 0), history.count)
        let recalled = historyPosition == history.count ? unsubmittedDraft : history[historyPosition]
        characters = Array(recalled.utf8)
        cursor = characters.count
    }
}
