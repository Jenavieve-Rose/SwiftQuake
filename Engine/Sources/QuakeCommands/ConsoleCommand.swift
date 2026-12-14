// SPDX-License-Identifier: GPL-2.0-or-later

/// One tokenized console line: a command name and its arguments.
///
/// ``CommandInterpreter`` makes one from each line's words (see ``CommandTokenizer``) and hands it to the
/// caller's closure when the name is a registered command. The first word is the name; the rest are
/// arguments, with any quotes already removed.
///
/// ```swift
/// let command = ConsoleCommand(words: CommandTokenizer.words(in: "map e1m1"))
/// // command?.name == "map", command?.arguments == ["e1m1"]
/// ```
public struct ConsoleCommand: Sendable, Hashable, CustomStringConvertible {
    /// The command name exactly as typed.
    ///
    /// Lookups lowercase it where Quake does.
    public let name: String

    /// The words after the name, in order.
    public let arguments: [String]

    /// Creates a command with the given `name` and `arguments`.
    ///
    /// - Parameters:
    ///   - name: The command name as typed.
    ///   - arguments: The words after the name. The default is none.
    public init(name: String, arguments: [String] = []) {
        self.name = name
        self.arguments = arguments
    }

    /// Creates a command from tokenized words, or `nil` for an empty line.
    ///
    /// - Parameter words: The words of one line; the first becomes the name and the rest the arguments.
    public init?(words: [String]) {
        guard let name = words.first else { return nil }
        self.init(name: name, arguments: Array(words.dropFirst()))
    }

    /// The name followed by the arguments, as one array of words.
    public var words: [String] { [name] + arguments }

    public var description: String { words.joined(separator: " ") }
}
