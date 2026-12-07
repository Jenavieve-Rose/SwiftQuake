// SPDX-License-Identifier: GPL-2.0-or-later
// Binding behavior follows id Software's WinQuake keys.c.

/// Maps key names such as `w`, `mouse1` or `uparrow` to the console text they run.
///
/// Key names are case-insensitive.
public struct KeyBindings: Sendable, Equatable {
    private var commandsByKey: [String: String] = [:]

    public init() {}

    public init(_ bindings: [String: String]) {
        for (key, command) in bindings {
            bind(key, to: command)
        }
    }

    public subscript(key: String) -> String? {
        commandsByKey[key.lowercased()]
    }

    public mutating func bind(_ key: String, to command: String) {
        commandsByKey[key.lowercased()] = command
    }

    public mutating func unbind(_ key: String) {
        commandsByKey.removeValue(forKey: key.lowercased())
    }

    public mutating func unbindAll() {
        commandsByKey.removeAll()
    }

    /// The keys bound to exactly `command`, sorted for display.
    public func keys(boundTo command: String) -> [String] {
        commandsByKey.filter { $0.value == command }.keys.sorted()
    }

    /// `bind "key" "command"` lines for `config.cfg`, sorted by key.
    public var archivedLines: [String] {
        commandsByKey.keys.sorted().map { key in "bind \"\(key)\" \"\(commandsByKey[key] ?? "")\"" }
    }
}
