// SPDX-License-Identifier: GPL-2.0-or-later
// What the host reads from and gives to a running level, after id Software's WinQuake host.c,
// host_cmd.c and cvar.c, where the host and server share these globals.
import QuakeFoundation
import QuakeVM

extension GameServer {
    /// `sv.name`.
    public var levelName: String { runtime.levelName }
    /// `sv.time`.
    public var time: Double { runtime.time }
    /// A Boolean value that indicates whether the level is paused.
    public var isPaused: Bool { runtime.isPaused }

    /// WinQuake's one `rand()`, which the host, client and server share.
    ///
    /// The host lends it to the server for each frame.
    public var random: QuakeRandomGenerator {
        get { machine.random }
        set { machine.random = newValue }
    }

    /// The console variables as the level sees them, including changes made by QuakeC's `cvar_set`.
    public var consoleVariables: [String: String] { runtime.levelBuiltins.consoleVariables }

    /// Takes the host's console variables: every name the level knows gets the host's value.
    ///
    /// Names the level doesn't already have are ignored. The server's settings are rebuilt only if a value
    /// changed.
    ///
    /// ```swift
    /// server.updateConsoleVariables(controls.variables.assignments)
    /// ```
    ///
    /// - Parameter assignments: The host's console variables, by name, with their values as text.
    public mutating func updateConsoleVariables(_ assignments: [String: String]) {
        var changed = false
        for (name, value) in assignments where runtime.levelBuiltins.consoleVariables[name].map({ $0 != value }) == true
        {
            runtime.levelBuiltins.consoleVariables[name] = value
            changed = true
        }
        if changed { runtime.settings = ServerSettings(runtime.levelBuiltins.consoleVariables) }
    }

    /// Returns the console text QuakeC queued for the host, and clears it.
    ///
    /// The text comes from the `localcmd` builtin and the `changelevel` builtin. The host runs it as
    /// console commands, so each piece is returned once.
    ///
    /// ```swift
    /// controls.queuedText += server.takeHostCommands()
    /// ```
    ///
    /// - Returns: The commands queued since the last call; empty if there are none.
    public mutating func takeHostCommands() -> String {
        defer { runtime.hostCommands = "" }
        return runtime.hostCommands
    }

    /// Returns what the server printed to the console since the last call, and clears it.
    ///
    /// ```swift
    /// consoleOutput += server.takeConsoleOutput()
    /// ```
    ///
    /// - Returns: The text printed since the last call; empty if there is none.
    public mutating func takeConsoleOutput() -> String {
        defer { runtime.consoleOutput = "" }
        return runtime.consoleOutput
    }

    /// A Boolean value that indicates whether to record the entities the first player touches.
    public var recordsPlayerTouches: Bool {
        get { runtime.recordsPlayerTouches }
        set { runtime.recordsPlayerTouches = newValue }
    }

    /// The entities the first player touched this level, first touch only, in order.
    public var playerTouches: [EntityID] { runtime.playerTouches }
}

/// What the scripted checks read of a player.
///
/// ``GameServer/status(of:)`` makes one by copying the fields out of the entity at that moment; it doesn't
/// change as the level runs. The values are the QuakeC fields as floats, as the program stores them.
///
/// ```swift
/// let status = server.status(of: EntityID(1))
/// if status.health <= 0 { stop() }
/// ```
public struct PlayerStatus: Sendable, Equatable {
    /// The player's position, in world units.
    public var origin: SIMD3<Float>

    /// The player's `health`.
    public var health: Float

    /// The player's `ammo_shells`.
    public var shells: Float

    /// The player's `items`, as a float holding the item bit field.
    public var items: Float
}

extension GameServer {
    /// Returns a snapshot of a player's position, health, shells and items.
    ///
    /// ```swift
    /// let origin = server.status(of: EntityID(1)).origin
    /// ```
    ///
    /// - Parameter entity: The player's entity.
    /// - Returns: The values the entity's fields hold now.
    public func status(of entity: EntityID) -> PlayerStatus {
        let fields = runtime.fields
        let entities = machine.entities
        return PlayerStatus(
            origin: entities[entity, fields.origin], health: entities[entity, fields.health],
            shells: entities[entity, fields.shells], items: entities[entity, fields.items])
    }

    /// Returns the entity's `classname`, or the empty string when it has none.
    ///
    /// ```swift
    /// if server.className(of: entity) == "item_sigil" { collected += 1 }
    /// ```
    ///
    /// - Parameter entity: The entity to read.
    /// - Returns: The class name, such as `"trigger_secret"`.
    public func className(of entity: EntityID) -> String {
        (try? machine.strings.string(machine.entities[entity, runtime.fields.className])) ?? ""
    }
}
