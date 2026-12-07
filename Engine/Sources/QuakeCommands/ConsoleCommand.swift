// SPDX-License-Identifier: GPL-2.0-or-later

/// One tokenized console line: a command name and its arguments.
public struct ConsoleCommand: Sendable, Hashable, CustomStringConvertible {
    /// The command name exactly as typed. Lookups lowercase it where Quake does.
    public let name: String
    public let arguments: [String]

    public init(name: String, arguments: [String] = []) {
        self.name = name
        self.arguments = arguments
    }

    /// Creates a command from tokenized words, or `nil` for an empty line.
    public init?(words: [String]) {
        guard let name = words.first else { return nil }
        self.init(name: name, arguments: Array(words.dropFirst()))
    }

    public var words: [String] { [name] + arguments }

    public var description: String { words.joined(separator: " ") }

    /// A `+action` command starts a held button such as `+forward`.
    public var isButtonPress: Bool { name.hasPrefix("+") && name.count > 1 }

    /// A `-action` command ends a held button.
    public var isButtonRelease: Bool { name.hasPrefix("-") && name.count > 1 }

    /// The button name without its `+` or `-` prefix.
    public var buttonName: String? {
        isButtonPress || isButtonRelease ? String(name.dropFirst()) : nil
    }
}
