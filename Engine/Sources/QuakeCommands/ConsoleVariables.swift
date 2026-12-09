// SPDX-License-Identifier: GPL-2.0-or-later
// Variable behavior follows id Software's WinQuake cvar.c.
import QuakeFoundation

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
