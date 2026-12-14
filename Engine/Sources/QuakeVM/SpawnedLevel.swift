// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeFoundation

/// A level after its entities spawned and before its first physics frame: what WinQuake's
/// `SV_SpawnServer` has built when `ED_LoadFromFile` returns.
///
/// ``LevelSpawner`` makes one by running the map's entity blocks through the QuakeC spawn functions.
/// The result holds the virtual machine with its entities and globals, what the builtins recorded while
/// they ran (precaches, light styles, the sign-on message and console variables), and the list of
/// entities that spawned. A server carries on from the machine; ``SpawnTrace`` prints a level for
/// comparison with the C engine.
///
/// ```swift
/// let level = try spawner.spawn(map, named: "e1m1")
/// print(level.entities.count, level.modelPrecache.count)
/// ```
public struct SpawnedLevel: Sendable {
    /// One entity whose spawn function ran, in the order they ran.
    ///
    /// Entities that were freed while spawning, or that had no spawn function, don't appear.
    public struct Entity: Equatable, Sendable {
        /// The entity's slot in the machine's entity table.
        public let id: EntityID

        /// The entity's `classname`, which names its spawn function.
        public let className: String
    }

    /// The virtual machine after every spawn function has run, with its globals, entities and strings.
    public var machine: VirtualMachine

    /// The entities whose spawn functions ran, in spawn order.
    public let entities: [Entity]

    /// Index 0 is the empty name, 1 the map, then its submodels and the precached models.
    public let modelPrecache: [String]
    /// Index 0 is the empty name.
    public let soundPrecache: [String]
    /// The light style strings QuakeC set, by style number.
    public let lightStyles: [Int: String]
    /// Static entities and ambient sounds for the sign-on message.
    public let signon: [UInt8]
    /// Builtin calls and pointer stores, when the spawner recorded them.
    public let trace: [String]?

    /// The console variables' values by name, as they stand after the spawn functions ran.
    ///
    /// The `cvar_set` builtin changes only a variable that already has a value, from the
    /// spawner's own defaults or its settings.
    public let consoleVariables: [String: String]

    /// Creates the result of spawning a level.
    ///
    /// Light style numbers whose string can't be resolved in the machine's table are dropped.
    ///
    /// - Parameters:
    ///   - machine: The machine the spawn functions ran in.
    ///   - entities: The entities that spawned, in order.
    ///   - builtins: The level builtins, which supply the precaches, light styles, sign-on bytes, trace and
    ///     console variables.
    init(machine: VirtualMachine, entities: [Entity], builtins: LevelBuiltins) {
        self.machine = machine
        self.entities = entities
        modelPrecache = builtins.modelPrecache
        soundPrecache = builtins.soundPrecache
        lightStyles = builtins.lightStyles.compactMapValues { try? machine.strings.string($0) }
        signon = builtins.signon.bytes
        trace = builtins.trace
        consoleVariables = builtins.consoleVariables
    }
}
