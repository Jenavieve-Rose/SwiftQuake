// SPDX-License-Identifier: GPL-2.0-or-later
// State follows id Software's WinQuake server.h (server_t, server_static_t); calls into QuakeC
// follow world.c (SV_TouchLinks) and sv_phys.c (SV_RunThink, SV_Impact).
import QuakeAssets
import QuakeFoundation
import QuakeVM

/// Everything a running level has besides its QuakeC machine: the collision world, the clients,
/// the messages being built and the clock. It runs the builtins QuakeC calls.
///
/// Methods that may run QuakeC take the machine as an `inout` parameter and pass the runtime back
/// to it, so touch and think functions can call builtins in turn.
struct ServerRuntime: LevelBuiltinHost, Sendable {
    /// `MAX_SCOREBOARD`: the most players a server can take.
    static let maximumClientLimit = 16
    /// `svs.maxclients`: the player slots, and the edicts after the world reserved for them.
    let maxClients: Int

    var levelBuiltins: LevelBuiltins
    var world: CollisionWorld
    let fields: ServerFields
    let globals: ServerGlobals
    /// The level's name, such as `e1m1` (`sv.name`).
    let levelName: String
    /// The CRC in the program's header, shown in the version banner.
    let programCRC: Int
    /// `svs.serverflags`: episode runes kept across levels; QuakeC sees them as `serverflags`.
    var serverFlags: Float = 0
    var settings: ServerSettings

    /// `sv.time`, in seconds; a level starts at 1.
    var time: Double = 1
    /// `host_frametime`: the length of the frame being run.
    var frameTime: Double = 0.1
    var isActive = false
    var isPaused = false
    /// `current_skill`: the skill the level spawned with.
    var skill = 0
    /// `sv.loadgame`: the edicts came from a save, so the player spawns as saved.
    var isLoadedGame = false

    var clients: [ClientSlot]
    /// `sv.datagram`: unreliable messages for every client this frame.
    var datagram = NetworkMessageWriter()
    /// `sv.reliable_datagram`: reliable messages for every client.
    var reliableDatagram = NetworkMessageWriter()
    /// `ent->baseline` of each entity, made when the level starts.
    var baselines: [EntityID: EntityBaseline] = [:]
    /// Under the extended profile, the baseline messages, sent at prespawn ahead of the statics (ledger L04).
    var prespawnBaselines: [[UInt8]] = []
    /// `sv.lastcheck`, `sv.lastchecktime` and `checkpvs` for `checkclient`.
    var lastCheckedClient = 0
    var lastCheckTime: Double = 0
    var checkVisibility: PotentiallyVisibleSet?
    /// `svs.changelevel_issued`.
    var isChangeLevelIssued = false
    /// Console text QuakeC queued for the host with `localcmd` and `changelevel`.
    var hostCommands = ""
    /// Console text printed by the server.
    var consoleOutput = ""
    /// The player whose command is being run (`sv_player`).
    var currentPlayer = EntityID(1)
    /// Entities the first player touched this level, in order, when `recordsPlayerTouches` is set.
    var recordsPlayerTouches = false
    /// `hipnotic` or `rogue`: changes how the active weapon is sent and what `give` does.
    var missionPack: MissionPack?
    var playerTouches: [EntityID] = []

    init(levelBuiltins: LevelBuiltins, map: BSPMap, levelName: String, program: QuakeProgram, maxClients: Int)
        throws(VirtualMachineError.Fault)
    {
        self.maxClients = maxClients
        clients = Array(repeating: ClientSlot(), count: maxClients)
        self.levelBuiltins = levelBuiltins
        fields = try ServerFields(program)
        globals = try ServerGlobals(program)
        world = CollisionWorld(map: map, fields: fields, profile: levelBuiltins.profile)
        self.levelName = levelName
        programCRC = program.crc
        self.levelBuiltins.consoleVariables = ServerSettings.defaults(merging: levelBuiltins.consoleVariables)
        settings = ServerSettings(self.levelBuiltins.consoleVariables)
    }

    /// `pr_global_struct->time = sv.time`.
    func setTime(_ machine: inout VirtualMachine) {
        machine.globals[globals.time] = Float(time)
    }

    /// `PR_ExecuteProgram`, with faults reported against the function that raised them.
    mutating func run(_ function: FunctionReference, machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        do {
            try machine.execute(function, builtins: &self)
        } catch {
            guard error.function != nil else { throw error.fault }
            throw .programError(error.description)
        }
    }

    /// Runs `function` with `self` and `other` set, restoring both afterwards, as touches do.
    mutating func run(
        _ function: FunctionReference, self entity: EntityID, other: EntityID, machine: inout VirtualMachine
    ) throws(VirtualMachineError.Fault) {
        let savedSelf = machine.globals[globals.selfEntity]
        let savedOther = machine.globals[globals.other]
        machine.globals[globals.selfEntity] = entity
        machine.globals[globals.other] = other
        try run(function, machine: &machine)
        machine.globals[globals.selfEntity] = savedSelf
        machine.globals[globals.other] = savedOther
    }

    /// Records a touch by the first player, for the scripted route's contact list.
    mutating func noteTouch(of entity: EntityID, by other: EntityID) {
        guard recordsPlayerTouches, other == EntityID(1), !playerTouches.contains(entity) else { return }
        playerTouches.append(entity)
    }

    /// Prints to the server console (`Con_Printf`).
    mutating func print(_ text: String) {
        consoleOutput += text
    }

    /// `SV_ModelIndex`: the precache slot of a model; the empty name is slot 0.
    func modelIndex(of name: String) throws(VirtualMachineError.Fault) -> Int {
        guard !name.isEmpty else { return 0 }
        guard let index = levelBuiltins.modelPrecache.firstIndex(of: name) else {
            throw .programError("SV_ModelIndex: model \(name) not precached")
        }
        return index
    }
}

/// What a client is told about an entity before any update (`entity_state_t` baseline).
/// The scalar fields are `int` in C, so each was truncated from its float when the baseline was made.
struct EntityBaseline: Sendable, Equatable {
    var origin = SIMD3<Float>.zero
    var angles = SIMD3<Float>.zero
    var modelIndex: Int32 = 0
    var frame: Int32 = 0
    var colormap: Int32 = 0
    var skin: Int32 = 0
    var effects: Int32 = 0
}
