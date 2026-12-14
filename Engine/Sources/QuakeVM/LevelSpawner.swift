// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake sv_main.c (SV_SpawnServer, up to the first physics frame) and
// pr_edict.c (ED_LoadFromFile).
import Foundation
import QuakeAssets
import QuakeFoundation

/// Turns a map's entity lump into edicts and runs each one's QuakeC spawn function.
///
/// A spawner holds what a level needs besides the map: the QuakeC program, a ``LevelResourceProvider``
/// for model bounds, and the server ``Settings`` that decide which entities survive. Its `spawn`
/// methods follow WinQuake's `SV_SpawnServer` up to the first physics frame: they set up the world
/// entity and the globals, parse each entity block, free the ones the skill or game mode excludes, and
/// run the spawn function of the rest, in map order. The result is a ``SpawnedLevel``.
///
/// ``Settings/profile`` chooses between WinQuake's limits and vkQuake's. Under the extended profile the
/// spawner also makes room in the sign-on before each spawn function, as vkQuake's `ED_LoadFromFile` does.
///
/// ```swift
/// var spawner = LevelSpawner(program: program, resources: assets)
/// spawner.settings.skill = 2
/// let level = try spawner.spawn(map, named: "e1m1")
/// ```
public struct LevelSpawner: Sendable {
    /// The server settings that decide which entities a level keeps and which limits it runs under.
    ///
    /// The defaults are a fresh single-player game on skill 1 (medium) under the classic profile.
    public struct Settings: Sendable {
        /// The `skill` console variable: 0 easy, 1 medium, 2 hard, 3 nightmare.
        ///
        /// Read through ``effectiveSkill``, which rounds it and clamps it to 0 through 3.
        public var skill: Float = 1

        /// The `deathmatch` console variable: non-zero for a deathmatch game.
        ///
        /// It is ignored when ``coop`` is non-zero.
        public var deathmatch: Float = 0

        /// The `coop` console variable: non-zero for a cooperative game.
        public var coop: Float = 0

        /// Cross-level flags such as the collected sigils.
        public var serverFlags: Float = 0

        /// The number of client slots the virtual machine is created with.
        public var clientSlots = 1

        /// The profile whose limits the level runs under.
        ///
        /// It sets the virtual machine's caps and the precache sizes. Under the extended profile, static
        /// entities and ambient sounds are also queued instead of written into the sign-on, and the sign-on is
        /// split into buffers (ledger L04). The spawner doesn't add the extended profile's entity fields: pass
        /// it a program that has been through ``QuakeProgram/adapted(to:)``.
        public var profile: EngineProfile = .classic

        /// Further console variables QuakeC may read with `cvar`.
        public var consoleVariables: [String: String] = [:]

        /// Creates settings for a single-player game on skill 1 under the classic profile.
        public init() {}

        /// SV_SpawnServer rounds `skill` and clamps it to 0...3.
        var effectiveSkill: Int { min(3, max(0, Int((skill + 0.5).truncatedToInt32))) }
    }

    /// Spawn flags that keep an entity out of a skill level or out of deathmatch.
    ///
    /// The values are WinQuake's `SPAWNFLAG_NOT_EASY` and its siblings, bits of an entity's
    /// `spawnflags` field that the map sets.
    private struct Inhibit: OptionSet {
        /// The flags as the bits in the `spawnflags` field.
        let rawValue: Int

        /// The entity isn't spawned on skill 0 (`SPAWNFLAG_NOT_EASY`).
        static let notEasy = Inhibit(rawValue: 256)

        /// The entity isn't spawned on skill 1 (`SPAWNFLAG_NOT_MEDIUM`).
        static let notMedium = Inhibit(rawValue: 512)

        /// The entity isn't spawned on skill 2 or 3 (`SPAWNFLAG_NOT_HARD`).
        static let notHard = Inhibit(rawValue: 1024)

        /// The entity isn't spawned in deathmatch (`SPAWNFLAG_NOT_DEATHMATCH`).
        static let notDeathmatch = Inhibit(rawValue: 2048)
    }

    /// WinQuake's `sv.time` while a level spawns.
    static let spawnTime: Float = 1

    /// The world's `solid` value: `SOLID_BSP`, which collides with its brush model.
    static let solidBSP: Float = 4

    /// The world's `movetype` value: `MOVETYPE_PUSH`.
    static let moveTypePush: Float = 7

    /// The QuakeC program whose spawn functions run.
    public let program: QuakeProgram

    /// Where model bounds come from when spawn functions precache models, or `nil` for none.
    public let resources: (any LevelResourceProvider)?

    /// The skill, game mode, profile and console variables the level spawns with.
    public var settings: Settings

    /// A Boolean value that indicates whether builtin calls and pointer stores are recorded, for the
    /// reference trace.
    public var recordsTrace = false

    /// The random number generator the level's QuakeC starts with.
    ///
    /// WinQuake has one `rand()` for the whole program, so a host that also runs a client passes the shared
    /// one in.
    public var random = QuakeRandomGenerator()

    /// Creates a spawner for a program.
    ///
    /// - Parameters:
    ///   - program: The QuakeC program whose spawn functions run, already adapted to the settings' profile
    ///     with ``QuakeProgram/adapted(to:)``.
    ///   - resources: Where model bounds come from, or `nil` for none.
    ///   - settings: The skill, game mode, profile and console variables to spawn with.
    public init(program: QuakeProgram, resources: (any LevelResourceProvider)?, settings: Settings = Settings()) {
        self.program = program
        self.resources = resources
        self.settings = settings
    }

    /// Spawns `maps/<name>.bsp` and returns the level as it stands before its first frame.
    ///
    /// ```swift
    /// let level = try spawner.spawn(map, named: "start")
    /// ```
    ///
    /// - Parameters:
    ///   - map: The map whose entity lump and brush models to spawn.
    ///   - name: The map's name without the `maps/` folder or `.bsp` extension. It sets the level's
    ///     `mapname` global and the model precache's map path.
    /// - Returns: The level after every spawn function has run.
    /// - Throws: `VirtualMachineError` when a spawn function or the engine's own set-up faults.
    public func spawn(_ map: BSPMap, named name: String) throws(VirtualMachineError) -> SpawnedLevel {
        try spawn(entities: map.entities, submodelBounds: map.submodels.map(\.cullingBounds), named: name)
    }

    /// Spawns a level from its entity blocks and the bounds of its brush submodels, the world first.
    ///
    /// `spawn(_:named:)` passes a map's; tests pass synthetic ones.
    ///
    /// ```swift
    /// let world = BSPBounds(minimum: SIMD3(-64, -64, -64), maximum: SIMD3(64, 64, 64))
    /// let level = try spawner.spawn(entities: entities, submodelBounds: [world, world], named: "test")
    /// ```
    ///
    /// - Parameters:
    ///   - mapEntities: The entity blocks, the world first.
    ///   - submodelBounds: The bounds of each brush model, the world first.
    ///   - name: The map's name without the `maps/` folder or `.bsp` extension.
    /// - Returns: The level after every spawn function has run.
    /// - Throws: `VirtualMachineError` when a spawn function or the engine's own set-up faults.
    public func spawn(
        entities mapEntities: [BSPMap.Entity], submodelBounds: [BSPBounds], named name: String
    ) throws(VirtualMachineError) -> SpawnedLevel {
        try spawn(entities: mapEntities, submodelBounds: submodelBounds, named: name) { $0 }.level
    }

    /// Spawns a level with spawn functions running through a host that wraps the level builtins.
    ///
    /// A server passes its own host so that every `setorigin` and `setmodel` also links the entity into its
    /// world in WinQuake's order. `makeHost` receives the builtins before the first entity spawns.
    ///
    /// The virtual machine and the builtins get the caps of ``Settings/profile``. When the profile queues
    /// statics as vkQuake does (ledger L04), ``spawnSignonReserve`` bytes of the sign-on are reserved before
    /// each spawn function.
    ///
    /// ```swift
    /// let (level, host) = try spawner.spawn(
    ///     entities: map.entities, submodelBounds: map.submodels.map(\.cullingBounds), named: name
    /// ) { builtins throws(VirtualMachineError) in
    ///     try Self.makeRuntime(builtins, map: map, levelName: name, program: program, maxClients: maxClients)
    /// }
    /// ```
    ///
    /// - Parameters:
    ///   - mapEntities: The entity blocks, the world first.
    ///   - submodelBounds: The bounds of each brush model, the world first.
    ///   - name: The map's name without the `maps/` folder or `.bsp` extension.
    ///   - makeHost: A closure called once, before the first entity spawns, with the new
    ///     ``LevelBuiltins``. It returns the host that runs the spawn functions' builtins, or throws.
    /// - Returns: The level after every spawn function has run, and the host, whose state the spawn
    ///   functions changed.
    /// - Throws: `VirtualMachineError` when `makeHost` throws, or a spawn function or the engine's own
    ///   set-up faults.
    public func spawn<Host: LevelBuiltinHost>(
        entities mapEntities: [BSPMap.Entity], submodelBounds: [BSPBounds], named name: String,
        makeHost: (LevelBuiltins) throws(VirtualMachineError) -> Host
    ) throws(VirtualMachineError) -> (level: SpawnedLevel, host: Host) {
        var machine = VirtualMachine(
            program: program, clientSlots: settings.clientSlots, limits: settings.profile.limits)
        machine.random = random
        let mapPath = "maps/\(name).bsp"
        var host = try makeHost(
            LevelBuiltins(
                mapPath: mapPath, submodelBounds: submodelBounds, program: program, resources: resources,
                consoleVariables: consoleVariables(), recordsTrace: recordsTrace,
                profile: settings.profile))
        let fields = LevelFields(program)
        var spawned: [SpawnedLevel.Entity] = []
        try Self.lift { () throws(VirtualMachineError.Fault) in
            try prepareWorld(&machine, mapPath: mapPath, levelName: name, fields: fields)
        }
        for (index, entity) in mapEntities.enumerated() {
            let spawn = try Self.lift { () throws(VirtualMachineError.Fault) in
                let id = index == 0 ? EntityID.world : try machine.entities.allocate(at: Self.spawnTime)
                return try parse(entity, into: id, of: &machine, fields: fields).map { (id, $0) }
            }
            guard let (id, function) = spawn else { continue }
            spawned.append(SpawnedLevel.Entity(id: id, className: function.className))
            try Self.lift { () throws(VirtualMachineError.Fault) in
                machine.globals[try require(machine.systemGlobals.selfEntity, "self")] = id
            }
            if settings.profile.follows(.signonStatics) {
                host.levelBuiltins.reserveSignonSpace(Self.spawnSignonReserve)
            }
            try machine.execute(function.function, builtins: &host)
        }
        machine.isLevelActive = true
        return (SpawnedLevel(machine: machine, entities: spawned, builtins: host.levelBuiltins), host)
    }

    /// The sign-on space, in bytes, reserved before each spawn function under the extended profile.
    ///
    /// vkQuake's `ED_LoadFromFile` (`pr_edict.c`) reserves the same with `SV_ReserveSignonSpace`, which starts a
    /// new sign-on buffer when the current one has less room. The classic profile reserves nothing.
    static let spawnSignonReserve = 512

    /// Runs engine-side work whose faults happen outside any QuakeC function.
    ///
    /// - Parameter body: The work to run. It is called once, at once.
    /// - Returns: What `body` returns.
    /// - Throws: A `VirtualMachineError` made from the fault `body` throws.
    private static func lift<Result>(
        _ body: () throws(VirtualMachineError.Fault) -> Result
    ) throws(VirtualMachineError) -> Result {
        do {
            return try body()
        } catch {
            throw VirtualMachineError(error)
        }
    }

    /// Sets up the world entity and the globals, as `SV_SpawnServer` does before `ED_LoadFromFile`.
    ///
    /// The world gets the map as its model, a solid of `SOLID_BSP` and a move type of `MOVETYPE_PUSH`.
    /// The `coop` global is set in a cooperative game, otherwise `deathmatch`; `mapname`, `serverflags`
    /// and `time` are set too.
    ///
    /// - Parameters:
    ///   - machine: The virtual machine to set up.
    ///   - mapPath: The map's path, such as `maps/start.bsp`, stored as the world's `model`.
    ///   - levelName: The map's name, stored in the `mapname` global.
    ///   - fields: The entity fields to write.
    /// - Throws: `VirtualMachineError.Fault` when the program lacks a field or global this needs.
    private func prepareWorld(
        _ machine: inout VirtualMachine, mapPath: String, levelName: String, fields: LevelFields
    ) throws(VirtualMachineError.Fault) {
        let world = EntityID.world
        machine.entities[world, try require(fields.model, "model")] = machine.strings.allocate(mapPath)
        machine.entities[world, try require(fields.modelIndex, "modelindex")] = 1
        machine.entities[world, try require(fields.solid, "solid")] = Self.solidBSP
        machine.entities[world, try require(fields.moveType, "movetype")] = Self.moveTypePush
        if settings.coop != 0 {
            machine.globals[try program.global("coop", as: Float.self)] = settings.coop
        } else {
            machine.globals[try program.global("deathmatch", as: Float.self)] = settings.deathmatch
        }
        machine.globals[try program.global("mapname", as: StringReference.self)] = machine.strings.allocate(levelName)
        machine.globals[try program.global("serverflags", as: Float.self)] = settings.serverFlags
        machine.globals[try require(machine.systemGlobals.time, "time")] = Self.spawnTime
    }

    /// Parses one entity block, then applies ED_LoadFromFile's filters.
    ///
    /// Returns the spawn function to run, or `nil` when the entity was freed instead.
    ///
    /// The entity is freed when its `spawnflags` exclude it from the current game (deathmatch, or the
    /// skill level), when it has no class name, or when the program has no function of that name.
    ///
    /// - Parameters:
    ///   - entity: The entity block from the map.
    ///   - id: The edict that receives the block's fields.
    ///   - machine: The virtual machine that holds the edict.
    ///   - fields: The entity fields to read.
    /// - Returns: The class name and spawn function to run, or `nil` when the entity was freed.
    /// - Throws: `VirtualMachineError.Fault` when a field can't be parsed or the program lacks a field.
    private func parse(
        _ entity: BSPMap.Entity, into id: EntityID, of machine: inout VirtualMachine, fields: LevelFields
    ) throws(VirtualMachineError.Fault) -> (className: String, function: FunctionReference)? {
        try EntityFieldParser(program: program).apply(entity, to: id, of: &machine)
        let flags = Inhibit(
            rawValue: Int(machine.entities[id, try require(fields.spawnFlags, "spawnflags")].truncatedToInt32))
        let excluded: Inhibit
        if settings.deathmatch != 0 && settings.coop == 0 {
            excluded = .notDeathmatch
        } else {
            excluded =
                [.notEasy, .notMedium, .notHard][settings.effectiveSkill == 0 ? 0 : min(settings.effectiveSkill, 2)]
        }
        let className = machine.entities[id, try require(fields.className, "classname")]
        guard !flags.contains(excluded), className != .empty,
            let function = program.function(named: try machine.strings.string(className))
        else {
            machine.freeEntity(id)
            return nil
        }
        return (try machine.strings.string(className), function)
    }

    /// Returns the console variables that spawn functions may read, as a fresh WinQuake server has them.
    ///
    /// ``Settings/consoleVariables`` is merged last, so it overrides these defaults.
    ///
    /// - Returns: The variables' values by name, as the strings the console would show.
    private func consoleVariables() -> [String: String] {
        let deathmatch = settings.coop != 0 ? 0 : settings.deathmatch
        var variables = [
            "skill": String(format: "%f", Double(settings.effectiveSkill)),
            "deathmatch": String(format: "%g", Double(deathmatch)),
            "coop": String(format: "%g", Double(settings.coop)),
            "teamplay": "0", "fraglimit": "0", "timelimit": "0", "noexit": "0", "samelevel": "0",
            "temp1": "0", "registered": "1", "sv_gravity": "800", "sv_aim": "0.93",
        ]
        variables.merge(settings.consoleVariables) { _, configured in configured }
        return variables
    }
}
