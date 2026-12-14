// SPDX-License-Identifier: GPL-2.0-or-later
// Binding behavior follows id Software's WinQuake keys.c (Key_SetBinding, Key_WriteBindings).
import QuakeFoundation

/// The console text each of the 256 keys runs.
///
/// A key is either never bound (`nil`) or bound to text, which `unbind` sets to the empty string.
/// The difference shows: `bind x` prints `"x" = ""` for an unbound key, and only never-bound mouse
/// and joystick buttons print the "is unbound" reminder.
///
/// The command interpreter owns one value and changes it through the `bind`, `unbind` and `unbindall`
/// commands. The keyboard reads it to decide what a key press runs, and ``archivedLines`` writes it
/// to `config.cfg`.
///
/// ```swift
/// var bindings = KeyBindings()
/// bindings.bind(.mouse1, to: "+attack")
/// bindings[.mouse1]               // "+attack"
/// bindings.unbind(.mouse1)
/// bindings[.mouse1]               // ""
/// bindings.archivedLines          // []
/// ```
public struct KeyBindings: Sendable, Equatable {
    /// The command text of each key, indexed by key number: `nil` for a key never bound.
    private var commandsByKey = [256 of String?](repeating: nil)

    /// Creates a table in which no key has ever been bound.
    public init() {}

    /// Accesses the command text bound to `key`.
    ///
    /// The value is `nil` for a key that was never bound and the empty string for one that was
    /// unbound. Setting it replaces the binding without any check of the text.
    ///
    /// - Parameter key: The key to look up or change.
    /// - Returns: The command text, or `nil` when `key` has never been bound.
    public subscript(key: Key) -> String? {
        get { commandsByKey[Int(key.number)] }
        set { commandsByKey[Int(key.number)] = newValue }
    }

    /// Binds `key` to `command`, replacing any earlier binding.
    ///
    /// ```swift
    /// bindings.bind(.space, to: "+jump")
    /// ```
    ///
    /// - Parameters:
    ///   - key: The key to bind.
    ///   - command: The console text the key runs.
    public mutating func bind(_ key: Key, to command: String) {
        self[key] = command
    }

    /// Unbinds `key` by setting its command to the empty string.
    ///
    /// The key reads as unbound but no longer as never bound, as in WinQuake's `Key_SetBinding` with an
    /// empty string.
    ///
    /// - Parameter key: The key to unbind.
    public mutating func unbind(_ key: Key) {
        self[key] = ""
    }

    /// Clears every key that has ever been bound.
    ///
    /// Never-bound keys stay `nil`.
    public mutating func unbindAll() {
        for index in commandsByKey.indices where commandsByKey[index] != nil {
            commandsByKey[index] = ""
        }
    }

    /// The `bind "key" "command"` lines for `config.cfg`, in key-number order, skipping empty bindings.
    ///
    /// The key is written by its ``Key/name``. This follows WinQuake's `Key_WriteBindings`.
    ///
    /// - Complexity: O(*n*), where *n* is the number of keys, 256.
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
