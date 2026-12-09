// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake sv_main.c (SV_SpawnServer, SV_SendReconnect), host.c
// (Host_ServerFrame, SV_DropClient) and sv_user.c (SV_RunClients).
import Foundation
import QuakeAssets
import QuakeFoundation
import QuakeNetworking
import QuakeVM

/// A running level: its QuakeC machine and the server around it. The host owns one and runs a
/// frame of it each host frame; the client talks to it only through a `LoopbackChannel`.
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
    ///   - previous: the level being left, whose clients stay connected and whose `serverflags`
    ///     carry over. `nil` for a new game, which clears the flags as `map` does.
    public init(
        level name: String, map: BSPMap, program: QuakeProgram, resources: (any LevelResourceProvider)?,
        consoleVariables: [String: String], random: QuakeRandomGenerator, previous: GameServer? = nil
    ) throws(VirtualMachineError) {
        var variables = consoleVariables
        if QuakeNumber.value(of: variables["coop"] ?? "0") != 0 { variables["deathmatch"] = "0.000000" }
        let skill = min(max((QuakeNumber.value(of: variables["skill"] ?? "1") + 0.5).truncatedToInt32, 0), 3)
        variables["skill"] = String(format: "%f", Double(skill))
        var spawner = LevelSpawner(program: program, resources: resources)
        spawner.settings.skill = Float(skill)
        spawner.settings.deathmatch = QuakeNumber.value(of: variables["deathmatch"] ?? "0")
        spawner.settings.coop = QuakeNumber.value(of: variables["coop"] ?? "0")
        spawner.settings.serverFlags = previous?.runtime.serverFlags ?? 0
        spawner.settings.clientSlots = ServerRuntime.clientCount
        spawner.settings.consoleVariables = variables
        spawner.random = random
        let (level, host) = try spawner.spawn(
            entities: map.entities, submodelBounds: map.submodels.map(\.cullingBounds), named: name
        ) { builtins throws(VirtualMachineError) in
            try Self.makeRuntime(builtins, map: map, levelName: name, program: program)
        }
        machine = level.machine
        runtime = host
        runtime.serverFlags = spawner.settings.serverFlags
        runtime.skill = Int(skill)
        if let previous { runtime.clients = previous.runtime.clients }
        try lift { (server: inout Self) throws(VirtualMachineError.Fault) in
            try server.start()
        }
    }

    private static func makeRuntime(
        _ builtins: LevelBuiltins, map: BSPMap, levelName: String, program: QuakeProgram
    ) throws(VirtualMachineError) -> ServerRuntime {
        do {
            return try ServerRuntime(levelBuiltins: builtins, map: map, levelName: levelName, program: program)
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

    /// `Host_ServerFrame`: accepts a new connection, runs the clients' commands, moves the world
    /// (unless paused or `runsWorld` is false, as when the menu or console is up in single
    /// player) and sends each client its messages.
    public mutating func runFrame(
        frameTime: Double, channel: inout LoopbackChannel, runsWorld: Bool
    ) throws(VirtualMachineError) {
        try lift { (server: inout Self) throws(VirtualMachineError.Fault) in
            try server.frame(frameTime: frameTime, channel: &channel, runsWorld: runsWorld)
        }
    }

    private mutating func frame(
        frameTime: Double, channel: inout LoopbackChannel, runsWorld: Bool
    ) throws(VirtualMachineError.Fault) {
        runtime.frameTime = frameTime
        machine.globals[runtime.globals.frameTime] = Float(frameTime)
        runtime.datagram.clear()
        if channel.acceptConnection() {
            guard let slot = runtime.clients.firstIndex(where: { !$0.isActive }) else {
                throw .programError("Host_CheckForNewClients: no free clients")
            }
            try runtime.connectClient(slot, machine: &machine)
        }
        try runClients(channel: &channel, runsWorld: runsWorld)
        if !runtime.isPaused && runsWorld { try runtime.runPhysics(machine: &machine) }
        try runtime.sendClientMessages(channel: &channel, machine: &machine)
    }

    /// `SV_RunClients`.
    private mutating func runClients(channel: inout LoopbackChannel, runsWorld: Bool) throws(VirtualMachineError.Fault)
    {
        for index in runtime.clients.indices where runtime.clients[index].isActive {
            runtime.currentPlayer = EntityID(index + 1)
            guard try runtime.readMessages(from: index, channel: &channel, machine: &machine) else {
                try dropClient(index)
                continue
            }
            guard runtime.clients[index].isSpawned else {
                runtime.clients[index].command = MoveCommand()
                continue
            }
            if !runtime.isPaused && runsWorld { try runtime.think(client: index, machine: &machine) }
        }
    }

    /// `SV_DropClient` for a client that left: QuakeC hears of it if the player was in the game.
    private mutating func dropClient(_ index: Int) throws(VirtualMachineError.Fault) {
        if runtime.clients[index].isSpawned {
            let savedSelf = machine.globals[runtime.globals.selfEntity]
            machine.globals[runtime.globals.selfEntity] = EntityID(index + 1)
            try runtime.run(machine.globals[runtime.globals.clientDisconnect], machine: &machine)
            machine.globals[runtime.globals.selfEntity] = savedSelf
        }
        runtime.print("Client \(runtime.clients[index].name) removed\n")
        runtime.clients[index] = ClientSlot()
        runtime.clients[index].oldFrags = -999_999
    }

    /// `SV_SaveSpawnparms`, run by `changelevel` before the next level spawns.
    public mutating func saveSpawnParameters() throws(VirtualMachineError) {
        try lift { (server: inout Self) throws(VirtualMachineError.Fault) in
            try server.runtime.saveSpawnParameters(machine: &server.machine)
        }
    }

    private mutating func lift(
        _ body: (inout Self) throws(VirtualMachineError.Fault) -> Void
    ) throws(VirtualMachineError) {
        do {
            try body(&self)
        } catch {
            throw VirtualMachineError(error)
        }
    }
}
