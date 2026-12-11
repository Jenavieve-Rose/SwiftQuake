// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake sv_main.c (SV_SpawnServer, SV_SendReconnect), host.c
// (Host_ServerFrame, SV_DropClient) and sv_user.c (SV_RunClients).
import Foundation
import QuakeAssets
import QuakeFoundation
import QuakeNetworking
import QuakeVM

/// A running level: its QuakeC machine and the server around it. The host owns one and runs a
/// frame of it each host frame; clients talk to it only through the connections of a `ServerNetwork`.
public struct GameServer: Sendable {
    /// The level's QuakeC state. Read it to inspect entities; the server changes it.
    public internal(set) var machine: VirtualMachine
    var runtime: ServerRuntime

    /// `SV_SpawnServer`: loads a level, runs its spawn functions and two physics frames, makes
    /// the baselines and sends the server info to clients already connected.
    ///
    /// - Parameters:
    ///   - consoleVariables: the host's console variables; `skill`, `deathmatch`, `coop` and the
    ///     `sv_` variables are read from here, and `consoleVariables` gives back their new values.
    ///   - maximumClients: `svs.maxclients`, 1 to 16; a level change keeps the previous level's.
    ///   - missionPack: `hipnotic` or `rogue` when that pack is the game.
    ///   - previous: the level being left, whose clients stay connected and whose `serverflags`
    ///     carry over. `nil` for a new game, which clears the flags as `map` does.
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

    /// SV_SpawnServer up to the end of ED_LoadFromFile: the level as its spawn functions leave it, run through
    /// the server's builtins so that spawn functions may also play sounds, drop to the floor or look for
    /// clients, as the mission packs' do. For the reference spawn trace.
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

    /// The end of `SV_SpawnServer`, once the entities exist.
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

    /// `SV_SendReconnect`: the message sent to every client before a level is replaced.
    public static var reconnectMessage: [UInt8] {
        var message = NetworkMessageWriter()
        message.write(ServerCommand.stuffText.rawValue)
        message.writeString(bytes: Array("reconnect\n".utf8))
        return message.bytes
    }

    // MARK: Frames

    /// `Host_ServerFrame`: accepts new connections, runs the clients' commands, moves the world
    /// (unless paused or `runsWorld` is false, as when the menu or console is up in single
    /// player) and sends each client its messages.
    public mutating func runFrame(
        frameTime: Double, network: inout ServerNetwork, runsWorld: Bool
    ) throws(VirtualMachineError) {
        try lift { (server: inout Self) throws(VirtualMachineError.Fault) in
            try server.frame(frameTime: frameTime, network: &network, runsWorld: runsWorld)
        }
    }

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

    /// `SV_RunClients`.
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

    /// `SV_SaveSpawnparms`, run by `changelevel` before the next level spawns.
    public mutating func saveSpawnParameters() throws(VirtualMachineError) {
        try lift { (server: inout Self) throws(VirtualMachineError.Fault) in
            try server.runtime.saveSpawnParameters(machine: &server.machine)
        }
    }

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
