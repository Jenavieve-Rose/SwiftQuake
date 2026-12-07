// SPDX-License-Identifier: GPL-2.0-or-later
// Key handling follows id Software's WinQuake keys.c (Key_Event) for keys sent to the game.
import QuakeCommands
import QuakeFoundation

/// Which keys are down, and the console text a key event queues.
///
/// Menus, the console's own line editing and the escape key's menu toggle arrive in Phase 8;
/// until then every key goes to the game.
struct KeyboardState: Sendable {
    /// The key number a `+button` typed at the console carries.
    static let consoleKey = -1

    private var isDown = [256 of Bool](repeating: false)
    private var repeatCounts = [256 of Int](repeating: 0)

    /// The console text printed and the commands queued for one key event.
    struct Result {
        var output = ""
        var commands: [String] = []
    }

    mutating func handle(_ event: KeyEvent, bindings: KeyBindings) -> Result {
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
        guard event.key != .escape, let binding = bindings[event.key] else { return result }
        // A button binding carries the key number, so the release can be matched to this key.
        result.commands = [binding.hasPrefix("+") ? "\(binding) \(event.key.number)\n" : binding + "\n"]
        return result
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
