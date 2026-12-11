// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake sv_main.c (SV_SpawnServer, up to the first physics frame) and
// pr_edict.c (ED_LoadFromFile).
import Foundation
import QuakeAssets
import QuakeFoundation

/// Turns a map's entity lump into edicts and runs each one's QuakeC spawn function.
public struct LevelSpawner: Sendable {
    /// The server settings that decide which entities a level keeps.
    public struct Settings: Sendable {
        public var skill: Float = 1
        public var deathmatch: Float = 0
        public var coop: Float = 0
        /// Cross-level flags such as the collected sigils.
        public var serverFlags: Float = 0
        public var clientSlots = 1
        /// The profile whose limits the level runs under.
        public var profile: EngineProfile = .classic
        /// Further console variables QuakeC may read with `cvar`.
        public var consoleVariables: [String: String] = [:]

        public init() {}

        /// SV_SpawnServer rounds `skill` and clamps it to 0...3.
        var effectiveSkill: Int { min(3, max(0, Int((skill + 0.5).truncatedToInt32))) }
    }

    /// Spawn flags that keep an entity out of a skill level or out of deathmatch.
    private struct Inhibit: OptionSet {
        let rawValue: Int
        static let notEasy = Inhibit(rawValue: 256)
        static let notMedium = Inhibit(rawValue: 512)
        static let notHard = Inhibit(rawValue: 1024)
        static let notDeathmatch = Inhibit(rawValue: 2048)
    }

    /// WinQuake's `sv.time` while a level spawns.
    static let spawnTime: Float = 1
    static let solidBSP: Float = 4
    static let moveTypePush: Float = 7

    public let program: QuakeProgram
    public let resources: (any LevelResourceProvider)?
    public var settings: Settings
    /// Record builtin calls and pointer stores, for the reference trace.
    public var recordsTrace = false
    /// The random number generator the level's QuakeC starts with. WinQuake has one `rand()`
    /// for the whole program, so a host that also runs a client passes the shared one in.
    public var random = QuakeRandomGenerator()

    public init(program: QuakeProgram, resources: (any LevelResourceProvider)?, settings: Settings = Settings()) {
        self.program = program
        self.resources = resources
        self.settings = settings
    }

    /// Spawns `maps/<name>.bsp` and returns the level as it stands before its first frame.
    public func spawn(_ map: BSPMap, named name: String) throws(VirtualMachineError) -> SpawnedLevel {
        try spawn(entities: map.entities, submodelBounds: map.submodels.map(\.cullingBounds), named: name)
    }

    /// Spawns a level from its entity blocks and the bounds of its brush submodels, the world
    /// first. `spawn(_:named:)` passes a map's; tests pass synthetic ones.
    public func spawn(
        entities mapEntities: [BSPMap.Entity], submodelBounds: [BSPBounds], named name: String
    ) throws(VirtualMachineError) -> SpawnedLevel {
        try spawn(entities: mapEntities, submodelBounds: submodelBounds, named: name) { $0 }.level
    }

    /// Spawns a level with spawn functions running through a host that wraps the level builtins,
    /// as a server does so that every `setorigin` and `setmodel` also links the entity into its
    /// world in WinQuake's order. `makeHost` receives the builtins before the first entity spawns.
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

    /// vkQuake reserves this much sign-on space before each spawn function (`ED_LoadFromFile`).
    static let spawnSignonReserve = 512

    /// Runs engine-side work whose faults happen outside any QuakeC function.
    private static func lift<Result>(
        _ body: () throws(VirtualMachineError.Fault) -> Result
    ) throws(VirtualMachineError) -> Result {
        do {
            return try body()
        } catch {
            throw VirtualMachineError(error)
        }
    }

    /// The parts of SV_SpawnServer before ED_LoadFromFile: the world entity and the globals.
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

    /// Parses one entity block, then applies ED_LoadFromFile's filters. Returns the spawn
    /// function to run, or `nil` when the entity was freed instead.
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

    /// The console variables spawn functions may read, as a fresh WinQuake server has them.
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
