// SPDX-License-Identifier: GPL-2.0-or-later
// Key handling follows id Software's WinQuake keys.c (Key_Event) for keys sent to the game.
import QuakeCommands
import QuakeFoundation

/// Which keys are down, and where a key event goes: to its binding, to the screen as a typed key, or
/// as escape, which can never be bound.
struct KeyboardState: Sendable {
    /// The key number a `+button` typed at the console carries.
    static let consoleKey = -1

    private var isDown = [256 of Bool](repeating: false)
    private var repeatCounts = [256 of Int](repeating: 0)

    /// The console text printed and the commands queued for one key event.
    struct Result {
        var output = ""
        var commands: [String] = []
        /// A key for the console, chat line or menu, already shifted.
        var typed: Key?
        var isEscape = false
    }

    /// Key_Event. With the console forced down (no level yet), console keys type at it even in the game.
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

    /// `consolekeys`: printable characters but the backquote and tilde, and the editing keys.
    static func isConsoleKey(_ key: Key) -> Bool {
        if key.number == UInt8(ascii: "`") || key.number == UInt8(ascii: "~") { return false }
        if (32...127).contains(key.number) { return true }
        return [
            .enter, .tab, .leftArrow, .rightArrow, .upArrow, .downArrow, .backspace, .pageUp, .pageDown, .shift,
            .mouseWheelUp, .mouseWheelDown,
        ].contains(key)
    }

    /// `menubound`: the function keys still run their bindings in a menu.
    static func isMenuBound(_ key: Key) -> Bool {
        (135...146).contains(key.number)
    }

    /// Lets go of every key that is down and returns the commands their releases queue.
    mutating func releaseAll(bindings: KeyBindings) -> [String] {
        var commands: [String] = []
        for index in isDown.indices where isDown[index] {
            commands += releaseCommands(for: Key(number: UInt8(index)), bindings: bindings)
        }
        isDown = [256 of Bool](repeating: false)
        repeatCounts = [256 of Int](repeating: 0)
        return commands
    }

    /// A release ends the `+button` bound to the key, and the one bound to its shifted key, so letting
    /// go of `1` also ends a button bound to `!`. Other bindings do nothing on release.
    private func releaseCommands(for key: Key, bindings: KeyBindings) -> [String] {
        guard key != .escape else { return [] }
        let candidates = key.shifted == key ? [key] : [key, key.shifted]
        return candidates.compactMap { candidate in
            guard let binding = bindings[candidate], binding.hasPrefix("+") else { return nil }
            return "-\(binding.dropFirst()) \(key.number)\n"
        }
    }
}
