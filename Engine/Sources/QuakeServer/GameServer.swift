// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake sv_main.c (SV_SpawnServer, SV_SendReconnect), host.c
// (Host_ServerFrame, SV_DropClient) and sv_user.c (SV_RunClients).
import Foundation
import QuakeAssets
import QuakeFoundation
import QuakeNetworking
import QuakeVM

/// A running level: its QuakeC machine and the server around it.
///
/// The host owns one and runs a frame of it each host frame; clients talk to it only through the
/// connections of a `ServerNetwork`. The value holds two parts. ``machine`` is the QuakeC virtual machine
/// with the level's entities and globals. The server's own state (the clients, the physics world, the
/// clock, the sign-on baselines) is kept beside it and is reached through the methods of this type and its
/// extensions.
///
/// A level is made once by the initializer, which follows `SV_SpawnServer`. A level change makes a new value
/// and passes the old one as `previous`, so its connected clients carry over.
/// ``runFrame(frameTime:network:runsWorld:)`` follows `Host_ServerFrame` and is what the host calls each
/// frame. ``savedGame(comment:)`` and ``restore(_:file:)`` save and load the level.
///
/// A level runs under one `EngineProfile` from start to end, chosen when it is made. The classic profile is
/// WinQuake's server, limits included. The extended profile has vkQuake's limits and its collision and
/// sign-on behaviour.
///
/// ```swift
/// var server = try GameServer(
///     level: "e1m1", map: try assets.map(named: "e1m1"), program: program, resources: assets,
///     consoleVariables: [:], random: QuakeRandomGenerator())
/// try server.runFrame(frameTime: 1.0 / 72, network: &network, runsWorld: true)
/// ```
public struct GameServer: Sendable {
    /// The level's QuakeC state.
    ///
    /// Read it to inspect entities; the server changes it.
    public internal(set) var machine: VirtualMachine

    /// The server's own state for the level: the clients, the physics world, the clock and the sign-on
    /// baselines.
    var runtime: ServerRuntime

    /// Creates a server for a level, as `SV_SpawnServer` does.
    ///
    /// The server loads the level's entities, runs their QuakeC spawn functions and then two physics
    /// frames, makes the baselines, and sends the server info to clients that are already connected.
    ///
    /// ```swift
    /// let next = try GameServer(
    ///     level: "e1m2", map: try assets.map(named: "e1m2"), program: program, resources: assets,
    ///     consoleVariables: variables.assignments, random: random, previous: server)
    /// ```
    ///
    /// - Parameters:
    ///   - name: The level's name, such as `e1m1`.
    ///   - map: The level's BSP file.
    ///   - program: The QuakeC program, from `progs.dat`.
    ///   - resources: Where the level's QuakeC code finds models and sounds that it precaches, or `nil`
    ///     when there are none.
    ///   - consoleVariables: The host's console variables by name. `skill`, `deathmatch`, `coop` and the
    ///     `sv_` variables are read from here. The server may change some, and the new values are in
    ///     ``consoleVariables`` afterwards. A `coop` value that isn't zero turns `deathmatch` off, and
    ///     `skill` is rounded and held between 0 and 3.
    ///   - random: The random number generator that QuakeC's `random` function draws from.
    ///   - maximumClients: The number of client slots (`svs.maxclients`), held between 1 and 16. A level
    ///     change keeps the previous level's number.
    ///   - previous: The level being left, whose clients stay connected and whose `serverflags` carry
    ///     over, or `nil` for a new game, which clears the flags as `map` does.
    ///   - missionPack: `hipnotic` or `rogue` when that pack is the game, or `nil` for the original game.
    ///   - profile: The profile the level runs under, which sets its limits and whether it follows WinQuake
    ///     or vkQuake where they differ. Load `map` with the same profile, and adapt `program` to it
    ///     (`QuakeProgram.adapted(to:)`).
    /// - Throws: `VirtualMachineError` when the QuakeC program faults while spawning the level.
    public init(
        level name: String, map: BSPMap, program: QuakeProgram, resources: (any LevelResourceProvider)?,
        consoleVariables: [String: String], random: QuakeRandomGenerator, maximumClients: Int = 1,
        previous: GameServer? = nil, missionPack: MissionPack? = nil, profile: EngineProfile = .classic
    ) throws(VirtualMachineError) {
        let maxClients = previous?.runtime.maxClients ?? min(max(maximumClients, 1), ServerRuntime.maximumClientLimit)
        var variables = consoleVariables
        if QuakeNumber.value(of: variables["coop"] ?? "0") != 0 { variables["deathmatch"] = "0.000000" }
        let skill = min(max((QuakeNumber.value(of: variables["skill"] ?? "1") + 0.5).truncatedToInt32, 0), 3)
        variables["skill"] = String(format: "%f", Double(skill))
        var spawner = LevelSpawner(program: program, resources: resources)
        spawner.settings.skill = Float(skill)
        spawner.settings.deathmatch = QuakeNumber.value(of: variables["deathmatch"] ?? "0")
        spawner.settings.coop = QuakeNumber.value(of: variables["coop"] ?? "0")
        spawner.settings.serverFlags = previous?.runtime.serverFlags ?? 0
        spawner.settings.clientSlots = maxClients
        spawner.settings.profile = profile
        spawner.settings.consoleVariables = variables
        spawner.random = random
        let (level, host) = try spawner.spawn(
            entities: map.entities, submodelBounds: map.submodels.map(\.cullingBounds), named: name
        ) { builtins throws(VirtualMachineError) in
            try Self.makeRuntime(builtins, map: map, levelName: name, program: program, maxClients: maxClients)
        }
        machine = level.machine
        runtime = host
        runtime.serverFlags = spawner.settings.serverFlags
        runtime.missionPack = missionPack
        runtime.skill = Int(skill)
        if let previous { runtime.clients = previous.runtime.clients }
        try lift { (server: inout Self) throws(VirtualMachineError.Fault) in
            try server.start()
        }
    }

    /// Returns the level as its spawn functions leave it, as `SV_SpawnServer` has it at the end of
    /// `ED_LoadFromFile`.
    ///
    /// The spawn functions run through the server's builtins, so they may also play sounds, drop to the
    /// floor or look for clients, as the mission packs' do. No physics frame runs and nobody connects.
    /// The `quaketool` spawn command uses this to make the reference spawn trace, and the host's profile
    /// selection uses it to find out whether a level fits the classic profile's limits.
    ///
    /// ```swift
    /// let level = try GameServer.spawnLevel(
    ///     named: "e1m1", map: try assets.map(named: "e1m1"), program: program,
    ///     resources: assets, recordsTrace: false)
    /// ```
    ///
    /// - Parameters:
    ///   - name: The level's name, such as `e1m1`.
    ///   - map: The level's BSP file.
    ///   - program: The QuakeC program, from `progs.dat`.
    ///   - resources: Where the level's QuakeC code finds models and sounds that it precaches, or `nil`
    ///     when there are none.
    ///   - recordsTrace: Whether to record builtin calls and pointer stores, for the reference trace.
    ///   - profile: The profile the level spawns under, which `map` and `program` should have been loaded
    ///     for.
    /// - Returns: The level, after its entities spawned and before its first physics frame.
    /// - Throws: `VirtualMachineError` when the QuakeC program faults while spawning the level.
    public static func spawnLevel(
        named name: String, map: BSPMap, program: QuakeProgram, resources: (any LevelResourceProvider)?,
        recordsTrace: Bool, profile: EngineProfile = .classic
    ) throws(VirtualMachineError) -> SpawnedLevel {
        var spawner = LevelSpawner(program: program, resources: resources)
        spawner.recordsTrace = recordsTrace
        spawner.settings.profile = profile
        return try spawner.spawn(
            entities: map.entities, submodelBounds: map.submodels.map(\.cullingBounds), named: name
        ) { builtins throws(VirtualMachineError) in
            try Self.makeRuntime(builtins, map: map, levelName: name, program: program, maxClients: 1)
        }.level
    }

    /// Returns the server's state for a level, turning any error into a `VirtualMachineError`.
    ///
    /// - Parameters:
    ///   - builtins: The level's builtin functions, which the new state takes over.
    ///   - map: The level's BSP file.
    ///   - levelName: The level's name, such as `e1m1`.
    ///   - program: The QuakeC program.
    ///   - maxClients: The number of client slots.
    /// - Returns: The new state.
    /// - Throws: `VirtualMachineError` when the state can't be made.
    private static func makeRuntime(
        _ builtins: LevelBuiltins, map: BSPMap, levelName: String, program: QuakeProgram, maxClients: Int
    ) throws(VirtualMachineError) -> ServerRuntime {
        do {
            return try ServerRuntime(
                levelBuiltins: builtins, map: map, levelName: levelName, program: program, maxClients: maxClients)
        } catch {
            throw VirtualMachineError(error)
        }
    }

    /// Finishes `SV_SpawnServer`, once the entities exist.
    ///
    /// The server is made active and runs two physics frames at 0.1 seconds each, so that entities
    /// settle. It then makes the baselines and sends the server info to each connected client.
    ///
    /// - Throws: `VirtualMachineError.Fault` when QuakeC faults during physics.
    private mutating func start() throws(VirtualMachineError.Fault) {
        runtime.isActive = true
        runtime.frameTime = 0.1
        try runtime.runPhysics(machine: &machine)
        try runtime.runPhysics(machine: &machine)
        try runtime.createBaselines(machine: machine)
        for index in runtime.clients.indices where runtime.clients[index].isActive {
            try runtime.sendServerInfo(to: index, machine: machine)
        }
    }

    /// The message that tells a client to sign on again, sent to every client before a level is
    /// replaced (`SV_SendReconnect`).
    ///
    /// It is an `svc_stufftext` that runs the console command `reconnect`.
    /// ``sendReconnect(network:)`` sends it.
    public static var reconnectMessage: [UInt8] {
        var message = NetworkMessageWriter()
        message.write(ServerCommand.stuffText.rawValue)
        message.writeString(bytes: Array("reconnect\n".utf8))
        return message.bytes
    }

    // MARK: Frames

    /// Runs one server frame: accepts new connections, runs the clients' commands, moves the world and
    /// sends each client its messages (`Host_ServerFrame`).
    ///
    /// The world doesn't move when the game is paused or `runsWorld` is `false`, as when the menu or
    /// console is up in single player. Connections and messages are still handled.
    ///
    /// ```swift
    /// try server.runFrame(frameTime: 1.0 / 72, network: &network, runsWorld: true)
    /// ```
    ///
    /// - Parameters:
    ///   - frameTime: The seconds this frame lasts. QuakeC sees it as `frametime`.
    ///   - network: The network that carries the clients' connections.
    ///   - runsWorld: Whether to run the world's physics and the players' movement this frame.
    /// - Throws: `VirtualMachineError` when QuakeC faults while handling the frame.
    public mutating func runFrame(
        frameTime: Double, network: inout ServerNetwork, runsWorld: Bool
    ) throws(VirtualMachineError) {
        try lift { (server: inout Self) throws(VirtualMachineError.Fault) in
            try server.frame(frameTime: frameTime, network: &network, runsWorld: runsWorld)
        }
    }

    /// Runs one server frame, leaving errors as `VirtualMachineError.Fault`.
    ///
    /// ``runFrame(frameTime:network:runsWorld:)`` wraps this to convert the error.
    ///
    /// - Parameters:
    ///   - frameTime: The seconds this frame lasts.
    ///   - network: The network that carries the clients' connections.
    ///   - runsWorld: Whether to run the world's physics and the players' movement this frame.
    /// - Throws: `VirtualMachineError.Fault` when QuakeC faults while handling the frame.
    private mutating func frame(
        frameTime: Double, network: inout ServerNetwork, runsWorld: Bool
    ) throws(VirtualMachineError.Fault) {
        runtime.frameTime = frameTime
        machine.globals[runtime.globals.frameTime] = Float(frameTime)
        runtime.datagram.clear()
        try checkForNewClients(network: &network)
        try runClients(network: &network, runsWorld: runsWorld)
        if !runtime.isPaused && runsWorld { try runtime.runPhysics(machine: &machine) }
        try runtime.sendClientMessages(network: &network, machine: &machine)
    }

    /// Reads each connected client's messages and runs its player's movement (`SV_RunClients`).
    ///
    /// A client whose messages can't be read is dropped. A client that hasn't spawned yet has its
    /// movement command cleared. Movement doesn't run while the game is paused or `runsWorld` is `false`.
    ///
    /// - Parameters:
    ///   - network: The network that carries the clients' connections.
    ///   - runsWorld: Whether to run the players' movement.
    /// - Throws: `VirtualMachineError.Fault` when QuakeC faults while handling a client.
    private mutating func runClients(network: inout ServerNetwork, runsWorld: Bool) throws(VirtualMachineError.Fault) {
        for index in runtime.clients.indices where runtime.clients[index].isActive {
            runtime.currentPlayer = EntityID(index + 1)
            guard try runtime.readMessages(from: index, network: &network, machine: &machine) else {
                try dropClient(index, network: &network)
                continue
            }
            guard runtime.clients[index].isSpawned else {
                runtime.clients[index].command = MoveCommand()
                continue
            }
            if !runtime.isPaused && runsWorld { try runtime.think(client: index, machine: &machine) }
        }
    }

    /// Asks QuakeC for each connected player's spawn parameters and stores them (`SV_SaveSpawnparms`).
    ///
    /// The `changelevel` command runs it before the next level spawns, so the players keep their items
    /// and health. The server flags are kept too.
    ///
    /// ```swift
    /// try server?.saveSpawnParameters()
    /// ```
    ///
    /// - Throws: `VirtualMachineError` when the QuakeC function `SetChangeParms` faults.
    public mutating func saveSpawnParameters() throws(VirtualMachineError) {
        try lift { (server: inout Self) throws(VirtualMachineError.Fault) in
            try server.runtime.saveSpawnParameters(machine: &server.machine)
        }
    }

    /// Runs `body` on the server and turns a `VirtualMachineError.Fault` it throws into a
    /// `VirtualMachineError`.
    ///
    /// - Parameter body: The work to do. It receives the server and may change it.
    /// - Throws: `VirtualMachineError` wrapping the fault that `body` threw.
    mutating func lift(
        _ body: (inout Self) throws(VirtualMachineError.Fault) -> Void
    ) throws(VirtualMachineError) {
        do {
            try body(&self)
        } catch {
            throw VirtualMachineError(error)
        }
    }
}
