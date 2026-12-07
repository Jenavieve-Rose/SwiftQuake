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
}
