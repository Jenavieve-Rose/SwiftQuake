// SPDX-License-Identifier: GPL-2.0-or-later
// Variable behavior follows id Software's WinQuake cvar.c.

/// A named setting the console can read and assign, such as `sensitivity`.
public struct ConsoleVariable: Sendable, Hashable {
    public let name: String
    public let defaultValue: String
    /// Archived variables are written to `config.cfg`.
    public let isArchived: Bool

    public init(_ name: String, defaultValue: String, isArchived: Bool = false) {
        self.name = name
        self.defaultValue = defaultValue
        self.isArchived = isArchived
    }

    public static let hostFrameRate = ConsoleVariable("host_framerate", defaultValue: "0")
    public static let sensitivity = ConsoleVariable("sensitivity", defaultValue: "3", isArchived: true)
    public static let soundVolume = ConsoleVariable("volume", defaultValue: "0.7", isArchived: true)
    public static let musicVolume = ConsoleVariable("bgmvolume", defaultValue: "1", isArchived: true)

    /// The variables the engine registers before any script runs.
    public static let engineDefaults: [ConsoleVariable] = [hostFrameRate, sensitivity, soundVolume, musicVolume]
}

/// The registered console variables and their current values.
///
/// Names are case-sensitive, as in `Cvar_FindVar`.
public struct ConsoleVariables: Sendable, Equatable {
    private var definitions: [String: ConsoleVariable] = [:]
    private var values: [String: String] = [:]

    public init(registering variables: [ConsoleVariable] = ConsoleVariable.engineDefaults) {
        for variable in variables {
            register(variable)
        }
    }

    public mutating func register(_ variable: ConsoleVariable) {
        definitions[variable.name] = variable
        values[variable.name] = variable.defaultValue
    }

    public func isRegistered(_ name: String) -> Bool {
        definitions[name] != nil
    }

    public subscript(_ variable: ConsoleVariable) -> String {
        values[variable.name] ?? variable.defaultValue
    }

    public func value(named name: String) -> String? {
        values[name]
    }

    /// Assigns a registered variable. Unregistered names are ignored and return `false`.
    @discardableResult
    public mutating func set(_ name: String, to value: String) -> Bool {
        guard isRegistered(name) else { return false }
        values[name] = value
        return true
    }

    public mutating func set(_ variable: ConsoleVariable, to value: String) {
        if !isRegistered(variable.name) { register(variable) }
        values[variable.name] = value
    }

    /// The variable's value read the way C's `atof` reads it: a leading number, or zero.
    public func number(_ variable: ConsoleVariable) -> Float {
        LeadingNumber.parse(self[variable])
    }

    /// `name "value"` lines for every archived variable, sorted by name.
    public var archivedAssignments: [String] {
        definitions.values
            .filter(\.isArchived)
            .map(\.name)
            .sorted()
            .map { name in "\(name) \"\(values[name] ?? "")\"" }
    }
}

/// Reads the longest numeric prefix of a string, as C's `atof` does for console values.
enum LeadingNumber {
    static func parse(_ text: String) -> Float {
        let trimmed = text.drop { $0 == " " || $0 == "\t" }
        var prefix = ""
        var hasSeenPoint = false
        for (offset, character) in trimmed.enumerated() {
            if offset == 0, character == "-" || character == "+" {
                prefix.append(character)
            } else if character.isASCII, character.isNumber {
                prefix.append(character)
            } else if character == ".", !hasSeenPoint {
                hasSeenPoint = true
                prefix.append(character)
            } else {
                break
            }
        }
        return Float(prefix) ?? Float(prefix + "0") ?? 0
    }
}
