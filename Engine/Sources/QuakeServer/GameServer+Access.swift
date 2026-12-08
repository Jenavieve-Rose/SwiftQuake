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
    public var isPaused: Bool { runtime.isPaused }

    /// WinQuake's one `rand()`, which the host, client and server share. The host lends it to
    /// the server for each frame.
    public var random: QuakeRandomGenerator {
        get { machine.random }
        set { machine.random = newValue }
    }

    /// The console variables as the level sees them, including changes made by QuakeC's `cvar_set`.
    public var consoleVariables: [String: String] { runtime.levelBuiltins.consoleVariables }

    /// Takes the host's console variables: every name the level knows gets the host's value.
    public mutating func updateConsoleVariables(_ assignments: [String: String]) {
        var changed = false
        for (name, value) in assignments where runtime.levelBuiltins.consoleVariables[name].map({ $0 != value }) == true
        {
            runtime.levelBuiltins.consoleVariables[name] = value
            changed = true
        }
        if changed { runtime.settings = ServerSettings(runtime.levelBuiltins.consoleVariables) }
    }

    /// Console text QuakeC queued for the host (`localcmd`, and the `changelevel` builtin), once.
    public mutating func takeHostCommands() -> String {
        defer { runtime.hostCommands = "" }
        return runtime.hostCommands
    }

    /// What the server printed to the console since the last call.
    public mutating func takeConsoleOutput() -> String {
        defer { runtime.consoleOutput = "" }
        return runtime.consoleOutput
    }

    /// Whether to record the entities the first player touches, for route checks.
    public var recordsPlayerTouches: Bool {
        get { runtime.recordsPlayerTouches }
        set { runtime.recordsPlayerTouches = newValue }
    }

    /// The entities the first player touched this level, first touch only, in order.
    public var playerTouches: [EntityID] { runtime.playerTouches }
}

/// What the scripted checks read of a player.
public struct PlayerStatus: Sendable, Equatable {
    public var origin: SIMD3<Float>
    public var health: Float
    public var shells: Float
    public var items: Float
}

extension GameServer {
    public func status(of entity: EntityID) -> PlayerStatus {
        let fields = runtime.fields
        let entities = machine.entities
        return PlayerStatus(
            origin: entities[entity, fields.origin], health: entities[entity, fields.health],
            shells: entities[entity, fields.shells], items: entities[entity, fields.items])
    }

    /// The entity's `classname`, or the empty string when it has none.
    public func className(of entity: EntityID) -> String {
        (try? machine.strings.string(machine.entities[entity, runtime.fields.className])) ?? ""
    }
}
