// SPDX-License-Identifier: GPL-2.0-or-later
// Binding behavior follows id Software's WinQuake keys.c (Key_SetBinding, Key_WriteBindings).
import QuakeFoundation

/// The console text each of the 256 keys runs.
///
/// A key is either never bound (`nil`) or bound to text, which `unbind` sets to the empty string.
/// The difference shows: `bind x` prints `"x" = ""` for an unbound key, and only never-bound mouse
/// and joystick buttons print the "is unbound" reminder.
public struct KeyBindings: Sendable, Equatable {
    private var commandsByKey = [256 of String?](repeating: nil)

    public init() {}

    public subscript(key: Key) -> String? {
        get { commandsByKey[Int(key.number)] }
        set { commandsByKey[Int(key.number)] = newValue }
    }

    public mutating func bind(_ key: Key, to command: String) {
        self[key] = command
    }

    public mutating func unbind(_ key: Key) {
        self[key] = ""
    }

    /// Clears every key that has ever been bound. Never-bound keys stay `nil`.
    public mutating func unbindAll() {
        for index in commandsByKey.indices where commandsByKey[index] != nil {
            commandsByKey[index] = ""
        }
    }

    /// `bind "key" "command"` lines for `config.cfg`, in key-number order, skipping empty bindings.
    public var archivedLines: [String] {
        commandsByKey.indices.compactMap { index in
            guard let command = commandsByKey[index], !command.isEmpty else { return nil }
            return "bind \"\(Key(number: UInt8(index)).name)\" \"\(command)\""
        }
    }

    public static func == (lhs: KeyBindings, rhs: KeyBindings) -> Bool {
        lhs.commandsByKey.elementsEqual(rhs.commandsByKey)
    }
}
