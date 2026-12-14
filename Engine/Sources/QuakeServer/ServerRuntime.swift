// SPDX-License-Identifier: GPL-2.0-or-later
// State follows id Software's WinQuake server.h (server_t, server_static_t); calls into QuakeC
// follow world.c (SV_TouchLinks) and sv_phys.c (SV_RunThink, SV_Impact).
import QuakeAssets
import QuakeFoundation
import QuakeVM

/// Everything a running level has besides its QuakeC machine: the collision world, the clients, the messages
/// being built and the clock.
///
/// It runs the builtins QuakeC calls.
///
/// Methods that may run QuakeC take the machine as an `inout` parameter and pass the runtime back
/// to it, so touch and think functions can call builtins in turn.
///
/// The runtime holds the state WinQuake keeps in `server_t` and `server_static_t`: the level's name and
/// clock, the settings read from the console variables, the client slots, and the datagrams that are
/// sent to the clients at the end of the frame. Its extensions implement the physics, the builtins and
/// the message writers. `GameServer` makes one for each level and owns it.
///
/// The level's engine profile comes with ``levelBuiltins``. The classic profile follows WinQuake throughout.
/// The extended profile takes vkQuake's side of the ledger entries that mods need, such as how boxes are traced
/// (L11) and what a client is sent while it signs on (L04, ``prespawnBaselines``), and it keeps each client's
/// messages within that client's ``ClientLimits``.
///
/// ```swift
/// var runtime = try ServerRuntime(
///     levelBuiltins: builtins, map: map, levelName: "e1m1", program: program, maxClients: 1)
/// runtime.setTime(&machine)
/// try runtime.run(function, machine: &machine)
/// ```
struct ServerRuntime: LevelBuiltinHost, Sendable {
    /// `MAX_SCOREBOARD`: the most players a server can take.
    static let maximumClientLimit = 16
    /// `svs.maxclients`: the player slots, and the edicts after the world reserved for them.
    let maxClients: Int

    /// The spawn-time builtins this runtime wraps, with the level state they keep: the console variables,
    /// the precache lists, the light styles and the sign-on message.
    ///
    /// It also holds the level's engine profile and, under the extended profile, the static entities and
    /// ambient sounds queued for each client's prespawn.
    var levelBuiltins: LevelBuiltins

    /// The level's collision world: its map and the entities linked into it.
    var world: CollisionWorld

    /// The offsets of the entity fields this server reads and writes, looked up in the program.
    let fields: ServerFields

    /// The offsets of the QuakeC globals this server reads and writes, looked up in the program.
    let globals: ServerGlobals
    /// The level's name, such as `e1m1` (`sv.name`).
    let levelName: String
    /// The CRC in the program's header, shown in the version banner.
    let programCRC: Int
    /// `svs.serverflags`: episode runes kept across levels; QuakeC sees them as `serverflags`.
    var serverFlags: Float = 0

    /// The console variables the server reads, as numbers.
    ///
    /// The owner of the runtime rebuilds it when a variable changes.
    var settings: ServerSettings

    /// `sv.time`, in seconds; a level starts at 1.
    var time: Double = 1
    /// `host_frametime`: the length of the frame being run.
    var frameTime: Double = 0.1
    /// A Boolean value that indicates whether the level has finished loading and is running.
    var isActive = false

    /// A Boolean value that indicates whether the game clock is stopped (`sv.paused`).
    var isPaused = false
    /// `current_skill`: the skill the level spawned with.
    var skill = 0
    /// A Boolean value that indicates whether the edicts came from a save, so the player spawns as saved
    /// (`sv.loadgame`).
    var isLoadedGame = false

    /// The player slots, one for each of `maxClients`; entity number `n` belongs to `clients[n - 1]`.
    var clients: [ClientSlot]

    /// `sv.datagram`: unreliable messages for every client this frame.
    var datagram = NetworkMessageWriter()
    /// `sv.reliable_datagram`: reliable messages for every client.
    var reliableDatagram = NetworkMessageWriter()
    /// `ent->baseline` of each entity, made when the level starts.
    var baselines: [EntityID: EntityBaseline] = [:]

    /// The baseline messages to send each client at prespawn, one for each entity with a baseline, under the
    /// extended profile.
    ///
    /// ``createBaselines(machine:)`` fills it, and ``continuePrespawn(_:)`` sends it ahead of the statics
    /// (ledger L04). Under the classic profile it stays empty, because the baselines go in the sign-on message.
    var prespawnBaselines: [[UInt8]] = []

    /// The entity number of the client `checkclient` last chose (`sv.lastcheck`).
    var lastCheckedClient = 0

    /// The value of ``time`` when `checkclient` last chose a client (`sv.lastchecktime`).
    var lastCheckTime: Double = 0

    /// The leaves visible from the chosen client's eyes, or `nil` before the first check (`checkpvs`).
    var checkVisibility: PotentiallyVisibleSet?
    /// A Boolean value that indicates whether QuakeC has already asked for a change of level
    /// (`svs.changelevel_issued`).
    var isChangeLevelIssued = false
    /// Console text QuakeC queued for the host with `localcmd` and `changelevel`.
    var hostCommands = ""
    /// Console text printed by the server.
    var consoleOutput = ""
    /// The player whose command is being run (`sv_player`).
    var currentPlayer = EntityID(1)
    /// A Boolean value that indicates whether the first player's touches are recorded in ``playerTouches``.
    var recordsPlayerTouches = false
    /// `hipnotic` or `rogue`: changes how the active weapon is sent and what `give` does.
    var missionPack: MissionPack?
    /// The entities the first player has touched, in the order it first touched them.
    ///
    /// It only grows while ``recordsPlayerTouches`` is set; see ``noteTouch(of:by:)``.
    var playerTouches: [EntityID] = []

    /// Creates the runtime for one level.
    ///
    /// The console variables in `levelBuiltins` are merged over the server's defaults, so every
    /// ``ServerVariable`` has a value, and ``settings`` is read from the result. Every client slot starts
    /// out unused. The collision world takes the engine profile of `levelBuiltins`, which decides how it traces.
    ///
    /// - Parameters:
    ///   - levelBuiltins: The spawn-time builtins and their state, including the console variables and the
    ///     engine profile.
    ///   - map: The level's BSP map, for the collision world.
    ///   - levelName: The level's name, such as `e1m1`.
    ///   - program: The loaded QuakeC program; the field and global offsets and the CRC come from it.
    ///   - maxClients: The number of player slots.
    /// - Throws: `VirtualMachineError.Fault` when the program lacks a field or global the server needs.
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

    /// Copies the server's clock to QuakeC's `time` global (`pr_global_struct->time = sv.time`).
    ///
    /// - Parameter machine: The machine whose `time` global is set, as a float.
    func setTime(_ machine: inout VirtualMachine) {
        machine.globals[globals.time] = Float(time)
    }

    /// Runs a QuakeC function with this runtime as its builtins (`PR_ExecuteProgram`).
    ///
    /// A fault raised inside a function is rethrown as a `programError` whose text names that function.
    /// The globals aren't touched, so the caller sets `self`, `other` and `time` first.
    ///
    /// - Parameters:
    ///   - function: The QuakeC function to run.
    ///   - machine: The machine to run it on.
    /// - Throws: `VirtualMachineError.Fault` when the function faults.
    mutating func run(_ function: FunctionReference, machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        do {
            try machine.execute(function, builtins: &self)
        } catch {
            guard error.function != nil else { throw error.fault }
            throw .programError(error.description)
        }
    }

    /// Runs a QuakeC function with `self` and `other` set, restoring both afterwards, as touches do.
    ///
    /// The old values come back only if the function returns; if it throws, they are left as the
    /// function set them.
    ///
    /// - Parameters:
    ///   - function: The QuakeC function to run, such as a touch function.
    ///   - entity: The entity to put in the `self` global.
    ///   - other: The entity to put in the `other` global.
    ///   - machine: The machine to run it on.
    /// - Throws: `VirtualMachineError.Fault` when the function faults.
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
    ///
    /// Nothing is recorded unless ``recordsPlayerTouches`` is set, and each entity is recorded once.
    ///
    /// - Parameters:
    ///   - entity: The entity that was touched.
    ///   - other: The entity that touched it; only the first player (entity 1) is recorded.
    mutating func noteTouch(of entity: EntityID, by other: EntityID) {
        guard recordsPlayerTouches, other == EntityID(1), !playerTouches.contains(entity) else { return }
        playerTouches.append(entity)
    }

    /// Appends text to the server console's output (`Con_Printf`).
    ///
    /// - Parameter text: The text to append, including any line break.
    mutating func print(_ text: String) {
        consoleOutput += text
    }

    /// Returns the precache slot of a model (`SV_ModelIndex`).
    ///
    /// The empty name is slot 0 without a lookup.
    ///
    /// - Parameter name: The model's file name, as QuakeC precached it.
    /// - Returns: The index of `name` in the model precache list.
    /// - Throws: `VirtualMachineError.Fault` when the model wasn't precached.
    func modelIndex(of name: String) throws(VirtualMachineError.Fault) -> Int {
        guard !name.isEmpty else { return 0 }
        guard let index = levelBuiltins.modelPrecache.firstIndex(of: name) else {
            throw .programError("SV_ModelIndex: model \(name) not precached")
        }
        return index
    }
}

/// What a client is told about an entity before any update (`entity_state_t` baseline).
///
/// The scalar fields are `int` in C, so each was truncated from its float when the baseline was made.
///
/// The server stores one in ``ServerRuntime/baselines`` for each entity when the level starts. A later
/// update to a client only needs to carry what differs from it, so a field left at its default here is
/// also the default for an entity that has no baseline.
///
/// ```swift
/// let baseline = baselines[entity] ?? EntityBaseline()
/// let moved = origin != baseline.origin
/// ```
struct EntityBaseline: Sendable, Equatable {
    /// The entity's position in the world, in world units.
    var origin = SIMD3<Float>.zero

    /// The entity's pitch, yaw and roll, in degrees.
    var angles = SIMD3<Float>.zero

    /// The entity's model, as an index into the model precache list; 0 for none.
    var modelIndex: Int32 = 0

    /// The entity's animation frame within its model.
    var frame: Int32 = 0

    /// The entity number of the player whose colours the model uses, or 0 for the skin's own colours.
    ///
    /// A baseline is made with a client's own entity number here and 0 for every other entity.
    var colormap: Int32 = 0

    /// The entity's skin number within its model.
    var skin: Int32 = 0

    /// The entity's effect bits, such as a muzzle flash or a glow.
    ///
    /// A baseline is made with 0 here.
    var effects: Int32 = 0
}
