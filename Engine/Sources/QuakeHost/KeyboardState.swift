// SPDX-License-Identifier: GPL-2.0-or-later
// Key handling follows id Software's WinQuake keys.c (Key_Event) for keys sent to the game.
import QuakeCommands
import QuakeFoundation

/// Which keys are down, and where a key event goes: to its binding, to the screen as a typed key, or
/// as escape, which can never be bound.
///
/// `GameHost` owns one and runs every ``KeyEvent`` through ``handle(_:bindings:destination:isConsoleForcedUp:)``.
/// The state remembers which of the 256 keys are down and how many events each has sent since it went down,
/// so that it can ignore auto-repeat and match a release to the key that started a `+button` command. It
/// doesn't run anything itself: the ``Result`` says what the host should print, queue or type.
///
/// ```swift
/// var keyboard = KeyboardState()
/// let result = keyboard.handle(.press(Key(number: UInt8(ascii: "w"))), bindings: bindings)
/// for command in result.commands { interpreter.enqueue(command) }
/// ```
struct KeyboardState: Sendable {
    /// The key number a `+button` typed at the console carries.
    static let consoleKey = -1

    /// Whether each key is down, indexed by key number.
    private var isDown = [256 of Bool](repeating: false)
    /// The number of down events each key has sent since it last went down, indexed by key number.
    ///
    /// A count above 1 means the event is an auto-repeat.
    private var repeatCounts = [256 of Int](repeating: 0)

    /// What one key event asks the host to do.
    ///
    /// An event normally fills in only one of ``commands``, ``typed`` or ``isEscape``. ``output`` can come
    /// with any of them.
    struct Result {
        /// The console text to print, such as the reminder for an unbound mouse button; empty when there is
        /// none.
        var output = ""

        /// The command lines to queue on the console, each ending in a newline.
        ///
        /// A press queues the key's binding. A release queues the `-` command that ends a `+button` binding.
        var commands: [String] = []

        /// A key for the console, chat line or menu, already shifted.
        var typed: Key?

        /// A Boolean value that indicates whether the event was escape, which opens or works the menu and
        /// can never be bound.
        var isEscape = false
    }

    /// Decides what a key going down or up does (`Key_Event`).
    ///
    /// A release ends the `+button` bound to the key. A press is sent to the key's binding, or typed if the
    /// destination wants the key. Holding a key repeats its press; only backspace and pause act on the repeats.
    /// With the console forced down (no level yet), console keys type at it even while the destination is the
    /// game.
    ///
    /// A binding that starts with `+` is queued with the key's number appended, so that the release can end the
    /// right button. Pressing an unbound mouse button or other external key prints a reminder in ``Result/output``.
    ///
    /// ```swift
    /// let result = keyboard.handle(event, bindings: interpreter.bindings, destination: screen.destination)
    /// if result.isEscape { screen.pressEscape(context: context, interpreter: &interpreter) }
    /// ```
    ///
    /// - Parameters:
    ///   - event: The key and whether it went down or up.
    ///   - bindings: The key bindings to look the key up in.
    ///   - destination: Where typed keys go now. The default is the game.
    ///   - isConsoleForcedUp: A Boolean value that indicates whether no level is shown, so the console takes
    ///     typing even though the destination is the game. The default is `false`.
    /// - Returns: The console text to print, the commands to queue, and the key to type, if any.
    mutating func handle(
        _ event: KeyEvent, bindings: KeyBindings, destination: KeyDestination = .game, isConsoleForcedUp: Bool = false
    ) -> Result {
        let index = Int(event.key.number)
        isDown[index] = event.isPressed
        guard event.isPressed else {
            repeatCounts[index] = 0
            return Result(commands: releaseCommands(for: event.key, bindings: bindings))
        }
        repeatCounts[index] += 1
        // Holding a key auto-repeats; only backspace and pause act on the repeats.
        if repeatCounts[index] > 1, event.key != .backspace, event.key != .pause { return Result() }

        var result = Result()
        if event.key.isExternalButton, bindings[event.key] == nil {
            result.output = "\(event.key.name) is unbound, hit F4 to set.\n"
        }
        // Escape opens the menu and can never be bound.
        if event.key == .escape {
            result.isEscape = true
            return result
        }
        let isConsoleKey = Self.isConsoleKey(event.key)
        let toBindings =
            switch destination {
            case .menu: Self.isMenuBound(event.key)
            case .console: !isConsoleKey
            case .game: !isConsoleForcedUp || !isConsoleKey
            case .message: false
            }
        guard toBindings else {
            result.typed = isDown[Int(Key.shift.number)] ? event.key.shifted : event.key
            return result
        }
        guard let binding = bindings[event.key] else { return result }
        // A button binding carries the key number, so the release can be matched to this key.
        result.commands = [binding.hasPrefix("+") ? "\(binding) \(event.key.number)\n" : binding + "\n"]
        return result
    }

    /// Returns `true` if the console types `key` rather than running its binding (`consolekeys`).
    ///
    /// The console keys are the printable characters except the backquote and tilde, and the editing keys.
    ///
    /// - Parameter key: The key to test.
    /// - Returns: `true` if `key` is a console key; otherwise, `false`.
    static func isConsoleKey(_ key: Key) -> Bool {
        if key.number == UInt8(ascii: "`") || key.number == UInt8(ascii: "~") { return false }
        if (32...127).contains(key.number) { return true }
        return [
            .enter, .tab, .leftArrow, .rightArrow, .upArrow, .downArrow, .backspace, .pageUp, .pageDown, .shift,
            .mouseWheelUp, .mouseWheelDown,
        ].contains(key)
    }

    /// Returns `true` if `key` still runs its binding while a menu has the keyboard (`menubound`).
    ///
    /// Only the function keys, numbered 135 to 146, do.
    ///
    /// - Parameter key: The key to test.
    /// - Returns: `true` if `key` is bound in menus; otherwise, `false`.
    static func isMenuBound(_ key: Key) -> Bool {
        (135...146).contains(key.number)
    }

    /// Lets go of every key that is down and returns the commands their releases queue.
    ///
    /// The host calls it when the window loses focus, so that no `+button` stays held.
    ///
    /// - Parameter bindings: The key bindings to look the released keys up in.
    /// - Returns: The `-` commands that end the `+button` bindings of the keys that were down.
    mutating func releaseAll(bindings: KeyBindings) -> [String] {
        var commands: [String] = []
        for index in isDown.indices where isDown[index] {
            commands += releaseCommands(for: Key(number: UInt8(index)), bindings: bindings)
        }
        isDown = [256 of Bool](repeating: false)
        repeatCounts = [256 of Int](repeating: 0)
        return commands
    }

    /// Returns the commands that a key's release runs.
    ///
    /// A release ends the `+button` bound to the key, and the one bound to its shifted key, so letting go of
    /// `1` also ends a button bound to `!`. Other bindings do nothing on release.
    ///
    /// - Parameters:
    ///   - key: The key that came up.
    ///   - bindings: The key bindings to look the key up in.
    /// - Returns: The `-` commands that end those buttons, each carrying `key`'s number and ending in a
    ///   newline. Escape never returns any.
    private func releaseCommands(for key: Key, bindings: KeyBindings) -> [String] {
        guard key != .escape else { return [] }
        let candidates = key.shifted == key ? [key] : [key, key.shifted]
        return candidates.compactMap { candidate in
            guard let binding = bindings[candidate], binding.hasPrefix("+") else { return nil }
            return "-\(binding.dropFirst()) \(key.number)\n"
        }
    }
}
