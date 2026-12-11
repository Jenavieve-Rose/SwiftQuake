// SPDX-License-Identifier: GPL-2.0-or-later
// Variable behavior follows id Software's WinQuake cvar.c.
import QuakeFoundation

/// A named setting the console can read and assign, such as `sensitivity`, declared by the module that reads it
/// (2.0 Phase 12): its default text, what kind of value it holds, its flags and a line of help.
///
/// The value is always kept as the text the player typed, as `cvar_t.string` is: the default `"2.0"` stays
/// `"2.0"` in `config.cfg` and on the console. The kind says how the engine reads it.
public struct ConsoleVariable: Sendable, Hashable {
    /// How the engine reads the text.
    public enum Kind: Sendable, Hashable {
        /// A number, read with `Q_atof`.
        case number
        /// 0 or 1.
        case toggle
        /// Text used as it is, such as a player name.
        case text
    }

    public struct Flags: OptionSet, Sendable, Hashable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        /// Written to `config.cfg` (`cvar_t.archive`, vkQuake's `CVAR_ARCHIVE`).
        public static let archive = Flags(rawValue: 1 << 0)
        /// A change is announced to every player (`cvar_t.server`, vkQuake's `CVAR_NOTIFY`).
        public static let announce = Flags(rawValue: 1 << 1)
    }

    public let name: String
    public let defaultValue: String
    public let kind: Kind
    public let flags: Flags
    /// One line saying what the variable does.
    public let help: String

    /// Archived variables are written to `config.cfg`.
    public var isArchived: Bool { flags.contains(.archive) }

    public init(_ name: String, defaultValue: String, kind: Kind = .number, flags: Flags = [], help: String = "") {
        self.name = name
        self.defaultValue = defaultValue
        self.kind = kind
        self.flags = flags
        self.help = help
    }

    public init(_ name: String, defaultValue: String, isArchived: Bool) {
        self.init(name, defaultValue: defaultValue, flags: isArchived ? .archive : [])
    }

    public static let hostFrameRate = ConsoleVariable(
        "host_framerate", defaultValue: "0", help: "Seconds each host frame advances the game; 0 follows the clock")
    public static let sensitivity = ConsoleVariable(
        "sensitivity", defaultValue: "3", flags: .archive, help: "Mouse speed")
    public static let soundVolume = ConsoleVariable(
        "volume", defaultValue: "0.7", flags: .archive, help: "Sound effects volume, 0 to 1")
    public static let musicVolume = ConsoleVariable(
        "bgmvolume", defaultValue: "1", flags: .archive, help: "Music volume, 0 to 1")

    /// The variables the engine registers before any script runs.
    public static let engineDefaults: [ConsoleVariable] = [hostFrameRate, sensitivity, soundVolume, musicVolume]
}

/// The registered console variables and their current text.
///
/// Names are case-sensitive, as in `Cvar_FindVar`, and a value's number is read with `Q_atof`.
public struct ConsoleVariables: Sendable, Equatable {
    private var definitions: [String: ConsoleVariable] = [:]
    private var values: [String: String] = [:]
    /// Names in registration order. WinQuake links each new variable at the head of its list.
    private var registrationOrder: [String] = []

    public init(registering variables: [ConsoleVariable] = ConsoleVariable.engineDefaults) {
        for variable in variables {
            register(variable)
        }
    }

    /// Registers a variable at its default value. A name already registered is left alone.
    @discardableResult
    public mutating func register(_ variable: ConsoleVariable) -> Bool {
        guard !isRegistered(variable.name) else { return false }
        definitions[variable.name] = variable
        values[variable.name] = variable.defaultValue
        registrationOrder.append(variable.name)
        return true
    }

    /// Every variable's name, newest first, as `cvar_vars` lists them.
    public var namesNewestFirst: [String] { registrationOrder.reversed() }

    /// The registered definition of a variable, as its module declared it.
    public func definition(named name: String) -> ConsoleVariable? {
        definitions[name]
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

    /// Every variable's current value, by name.
    public var assignments: [String: String] { values }

    /// Assigns a registered variable. Unregistered names are ignored and return `false`.
    @discardableResult
    public mutating func set(_ name: String, to value: String) -> Bool {
        guard isRegistered(name) else { return false }
        values[name] = value
        return true
    }

    public mutating func set(_ variable: ConsoleVariable, to value: String) {
        register(variable)
        values[variable.name] = value
    }

    /// The variable's numeric value, read the way `Cvar_Set` stores it.
    public func number(_ variable: ConsoleVariable) -> Float {
        QuakeNumber.value(of: self[variable])
    }

    /// `name "value"` lines for every archived variable, newest registration first, as `Cvar_WriteVariables`
    /// walks its list.
    public var archivedAssignments: [String] {
        registrationOrder.reversed().compactMap { name in
            guard definitions[name]?.isArchived == true else { return nil }
            return "\(name) \"\(values[name] ?? "")\""
        }
    }
}
