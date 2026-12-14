// SPDX-License-Identifier: GPL-2.0-or-later
// Variable behavior follows id Software's WinQuake cvar.c.
import QuakeFoundation

/// The definition of a named setting the console can read and assign, such as `sensitivity`.
///
/// The module that reads a variable declares it (2.0 Phase 12): its ``name``, its default text, what
/// ``Kind`` of value it holds, its ``Flags`` and a line of ``help``. A ``ConsoleVariable`` is only that
/// definition. The current value lives in ``ConsoleVariables``, which registers definitions and stores their
/// values.
///
/// The value is always kept as the text the player typed, as `cvar_t.string` is: the default `"2.0"` stays
/// `"2.0"` in `config.cfg` and on the console. The kind says how the engine reads it.
///
/// ```swift
/// let variable = ConsoleVariable("crosshair", defaultValue: "1", kind: .toggle, flags: .archive,
///     help: "1 draws a crosshair")
/// var variables = ConsoleVariables(registering: [variable])
/// variables.set(variable, to: "0")
/// ```
public struct ConsoleVariable: Sendable, Hashable {
    /// The way the engine reads a variable's text.
    ///
    /// The module that declares the variable chooses the kind, which describes the value and isn't enforced:
    /// ``ConsoleVariables`` stores whatever text it is given, whatever the kind. A test checks that every
    /// registered default is text its kind can read.
    ///
    /// ```swift
    /// let name = ConsoleVariable("_cl_name", defaultValue: "player", kind: .text, flags: .archive)
    /// ```
    public enum Kind: Sendable, Hashable {
        /// A number, read with `Q_atof`.
        case number

        /// A switch that is 0 or 1.
        case toggle

        /// Text used as it is, such as a player name.
        case text
    }

    /// The set of properties that say how the engine treats a variable's value.
    ///
    /// WinQuake keeps each as a separate Boolean in `cvar_t`, and vkQuake as a bit in `cvar_t.flags`. The bits
    /// here are SwiftQuake's own: ``announce`` isn't the bit that vkQuake's `CVAR_NOTIFY` has. `cvarlist` marks
    /// a variable with `*` for ``archive`` and `s` for ``announce``.
    ///
    /// ```swift
    /// let isSaved = variable.flags.contains(.archive)
    /// ```
    public struct Flags: OptionSet, Sendable, Hashable {
        /// The flags as a bit field.
        ///
        /// - Bit 0: ``archive``.
        /// - Bit 1: ``announce``.
        public let rawValue: Int

        /// Creates a set of flags from its bit field.
        ///
        /// - Parameter rawValue: The bits, as ``rawValue`` lists them.
        public init(rawValue: Int) { self.rawValue = rawValue }

        /// The flag of a variable that is written to `config.cfg` (`cvar_t.archive`, vkQuake's
        /// `CVAR_ARCHIVE`).
        public static let archive = Flags(rawValue: 1 << 0)

        /// The flag of a variable whose changes are announced to every player (`cvar_t.server`, vkQuake's
        /// `CVAR_NOTIFY`).
        ///
        /// Nothing in this module makes the announcement. The server does, for the variables that its own
        /// `ServerVariable.isAnnounced` names, which are the ones it declares with this flag.
        public static let announce = Flags(rawValue: 1 << 1)
    }

    /// The name typed at the console, which is case-sensitive.
    public let name: String

    /// The value, as text, the variable has when it is registered.
    public let defaultValue: String

    /// The way the engine reads the variable's text.
    public let kind: Kind

    /// The flags that say whether the variable is saved and whether its changes are announced.
    public let flags: Flags

    /// One line saying what the variable does, or an empty string when the definition has none.
    public let help: String

    /// A Boolean value that indicates whether the variable is written to `config.cfg`.
    ///
    /// It is `true` when ``flags`` contains ``Flags/archive``.
    public var isArchived: Bool { flags.contains(.archive) }

    /// Creates a variable definition.
    ///
    /// ```swift
    /// let sensitivity = ConsoleVariable("sensitivity", defaultValue: "3", flags: .archive, help: "Mouse speed")
    /// ```
    ///
    /// - Parameters:
    ///   - name: The name typed at the console.
    ///   - defaultValue: The starting value as text.
    ///   - kind: How the engine reads the text. The default is ``Kind/number``.
    ///   - flags: Whether the value is saved and its changes announced. The default is neither.
    ///   - help: One line saying what the variable does. The default is an empty string.
    public init(_ name: String, defaultValue: String, kind: Kind = .number, flags: Flags = [], help: String = "") {
        self.name = name
        self.defaultValue = defaultValue
        self.kind = kind
        self.flags = flags
        self.help = help
    }

    /// Creates the definition of a number that is or isn't saved, with no help text.
    ///
    /// - Parameters:
    ///   - name: The name typed at the console.
    ///   - defaultValue: The starting value as text.
    ///   - isArchived: Whether the value is saved to `config.cfg`.
    public init(_ name: String, defaultValue: String, isArchived: Bool) {
        self.init(name, defaultValue: defaultValue, flags: isArchived ? .archive : [])
    }

    /// The seconds each host frame advances the game, or 0 to follow the clock (`host_framerate`).
    ///
    /// The default is 0, and the value isn't saved.
    public static let hostFrameRate = ConsoleVariable(
        "host_framerate", defaultValue: "0", help: "Seconds each host frame advances the game; 0 follows the clock")

    /// The mouse speed, which multiplies all mouse movement (`sensitivity`).
    ///
    /// The default is 3, and the value is saved to `config.cfg`.
    public static let sensitivity = ConsoleVariable(
        "sensitivity", defaultValue: "3", flags: .archive, help: "Mouse speed")

    /// The sound effects volume, from 0 to 1 (`volume`).
    ///
    /// The default is 0.7, and the value is saved to `config.cfg`.
    public static let soundVolume = ConsoleVariable(
        "volume", defaultValue: "0.7", flags: .archive, help: "Sound effects volume, 0 to 1")

    /// The music volume, from 0 to 1 (`bgmvolume`).
    ///
    /// The default is 1, and the value is saved to `config.cfg`.
    public static let musicVolume = ConsoleVariable(
        "bgmvolume", defaultValue: "1", flags: .archive, help: "Music volume, 0 to 1")

    /// The variables the engine registers before any script runs.
    ///
    /// The game's other variables are declared by the modules that read them and registered after these.
    public static let engineDefaults: [ConsoleVariable] = [hostFrameRate, sensitivity, soundVolume, musicVolume]
}

/// The registered console variables and their current text.
///
/// Names are case-sensitive, as in `Cvar_FindVar`, and a value's number is read with `Q_atof`.
///
/// ``CommandInterpreter`` owns one and hands a copy to each registered command through
/// ``CommandContext``. Values are always text; ``number(_:)`` reads one as a `Float`.
///
/// ```swift
/// var variables = ConsoleVariables()
/// variables.set("volume", to: "0.5")
/// let volume = variables.number(.soundVolume)  // 0.5
/// ```
public struct ConsoleVariables: Sendable, Equatable {
    /// The registered definitions, by name.
    private var definitions: [String: ConsoleVariable] = [:]

    /// The current value of each registered variable, by name.
    private var values: [String: String] = [:]

    /// Names in registration order.
    ///
    /// WinQuake links each new variable at the head of its list.
    private var registrationOrder: [String] = []

    /// Creates a set with `variables` registered at their default values.
    ///
    /// - Parameter variables: The variables to register. The default is ``ConsoleVariable/engineDefaults``.
    public init(registering variables: [ConsoleVariable] = ConsoleVariable.engineDefaults) {
        for variable in variables {
            register(variable)
        }
    }

    /// Registers a variable at its default value.
    ///
    /// A name already registered is left alone.
    ///
    /// - Parameter variable: The variable to add.
    /// - Returns: `true` if it was added; `false` if the name was already registered.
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

    /// Returns the registered definition of the variable called `name`, as its module declared it.
    ///
    /// ```swift
    /// let flags = variables.definition(named: "sensitivity")?.flags ?? []
    /// // flags.contains(.archive) == true
    /// ```
    ///
    /// - Parameter name: The variable name. It is case-sensitive.
    /// - Returns: The definition, or `nil` if no such variable is registered.
    public func definition(named name: String) -> ConsoleVariable? {
        definitions[name]
    }

    /// Returns `true` if a variable named `name` is registered; otherwise, `false`.
    ///
    /// - Parameter name: The variable name. It is case-sensitive.
    /// - Returns: Whether the name is registered.
    public func isRegistered(_ name: String) -> Bool {
        definitions[name] != nil
    }

    /// Accesses the current value of `variable`, or its default value if it isn't registered.
    ///
    /// - Parameter variable: The variable to read.
    /// - Returns: The value as text.
    public subscript(_ variable: ConsoleVariable) -> String {
        values[variable.name] ?? variable.defaultValue
    }

    /// Returns the current value of the variable called `name`.
    ///
    /// - Parameter name: The variable name. It is case-sensitive.
    /// - Returns: The value as text, or `nil` if no such variable is registered.
    public func value(named name: String) -> String? {
        values[name]
    }

    /// Every variable's current value, by name.
    public var assignments: [String: String] { values }

    /// Assigns a registered variable.
    ///
    /// Unregistered names are ignored and return `false`.
    ///
    /// - Parameters:
    ///   - name: The variable name. It is case-sensitive.
    ///   - value: The new value as text.
    /// - Returns: `true` if the variable exists and was assigned; `false` otherwise.
    @discardableResult
    public mutating func set(_ name: String, to value: String) -> Bool {
        guard isRegistered(name) else { return false }
        values[name] = value
        return true
    }

    /// Assigns `variable`, registering it first if it isn't registered.
    ///
    /// - Parameters:
    ///   - variable: The variable to assign.
    ///   - value: The new value as text.
    public mutating func set(_ variable: ConsoleVariable, to value: String) {
        register(variable)
        values[variable.name] = value
    }

    /// Returns the variable's numeric value, read the way `Cvar_Set` stores it.
    ///
    /// - Parameter variable: The variable to read.
    /// - Returns: The value parsed with `QuakeNumber`, which follows `Q_atof`; 0 when it isn't a number.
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
