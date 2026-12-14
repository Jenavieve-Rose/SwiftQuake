// SPDX-License-Identifier: GPL-2.0-or-later
// Variable behavior follows id Software's WinQuake cvar.c.
import QuakeFoundation

/// A named setting the console can read and assign, such as `sensitivity`.
///
/// A ``ConsoleVariable`` is only the definition: its name, starting value and whether it is saved. The
/// current value lives in ``ConsoleVariables``, which registers definitions and stores their values.
///
/// ```swift
/// let variable = ConsoleVariable("sensitivity", defaultValue: "3", isArchived: true)
/// var variables = ConsoleVariables(registering: [variable])
/// variables.set(variable, to: "5")
/// ```
public struct ConsoleVariable: Sendable, Hashable {
    /// The name typed at the console.
    ///
    /// Names are case-sensitive.
    public let name: String

    /// The value, as text, the variable has when it is registered.
    public let defaultValue: String

    /// A Boolean value that indicates whether the variable is written to `config.cfg`.
    public let isArchived: Bool

    /// Creates a variable definition.
    ///
    /// - Parameters:
    ///   - name: The name typed at the console.
    ///   - defaultValue: The starting value as text.
    ///   - isArchived: Whether the value is saved to `config.cfg`. The default is `false`.
    public init(_ name: String, defaultValue: String, isArchived: Bool = false) {
        self.name = name
        self.defaultValue = defaultValue
        self.isArchived = isArchived
    }

    /// `host_framerate`: a fixed frame time, or 0 to use the real one.
    ///
    /// Not archived.
    public static let hostFrameRate = ConsoleVariable("host_framerate", defaultValue: "0")
    /// `sensitivity`: the mouse look speed.
    ///
    /// Archived; the default is 3.
    public static let sensitivity = ConsoleVariable("sensitivity", defaultValue: "3", isArchived: true)
    /// `volume`: the sound effects volume.
    ///
    /// Archived; the default is 0.7.
    public static let soundVolume = ConsoleVariable("volume", defaultValue: "0.7", isArchived: true)
    /// `bgmvolume`: the music volume.
    ///
    /// Archived; the default is 1.
    public static let musicVolume = ConsoleVariable("bgmvolume", defaultValue: "1", isArchived: true)

    /// The variables the engine registers before any script runs.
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
