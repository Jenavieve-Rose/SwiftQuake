// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake sv_main.c (SV_SendClientDatagram, SV_UpdateToReliableMessages,
// SV_SendClientMessages) and host_cmd.c (Host_Spawn_f).
import QuakeFoundation
import QuakeNetworking
import QuakeVM

extension ServerRuntime {
    /// `SV_SendNop` and the sign-on keepalive: a client still loading hears from the server at
    /// least this often, in seconds.
    static let keepaliveInterval = 5.0

    /// Sends each client its updates for the frame, as `SV_SendClientMessages` does.
    ///
    /// Frag changes and broadcast messages are first copied into every client's reliable message. A spawned
    /// client then gets the unreliable update (see `sendDatagram`); one still signing on gets a keepalive
    /// if it has heard nothing for ``keepaliveInterval`` seconds. After that, any reliable message the
    /// connection can take is sent. A client whose connection fails or whose message overflows is dropped
    /// without goodbyes. Muzzle flashes are cleared at the end.
    ///
    /// Under the extended profile a client in the middle of vkQuake's prespawn first gets as much more of it as
    /// its message has room for (see ``continuePrespawn(_:)``). Its sign-on isn't finished until the last of
    /// those messages has gone, where a classic sign-on is one message.
    ///
    /// ```swift
    /// try runtime.sendClientMessages(network: &network, machine: &machine)
    /// ```
    ///
    /// - Parameters:
    ///   - network: The network the clients' connections belong to.
    ///   - machine: The virtual machine whose entities supply the updates.
    /// - Throws: `VirtualMachineError.Fault` when reading the entities for an update faults.
    mutating func sendClientMessages(network: inout ServerNetwork, machine: inout VirtualMachine)
        throws(VirtualMachineError.Fault)
    {
        updateToReliableMessages(machine: machine)
        for index in clients.indices where clients[index].isActive {
            guard let connection = clients[index].connection else { continue }
            if clients[index].isSpawned {
                guard try sendDatagram(to: index, over: connection, network: &network, machine: &machine) else {
                    dropCrashedClient(index, network: &network)
                    continue
                }
            } else if !clients[index].sendsSignon {
                if network.time - clients[index].lastMessageTime > Self.keepaliveInterval {
                    network.sendUnreliable([ServerCommand.nop.rawValue], to: connection)
                    clients[index].lastMessageTime = network.time
                }
                continue
            }
            if !clients[index].isSpawned { continuePrespawn(index) }
            guard !clients[index].message.isEmpty, network.canSendReliable(to: connection) else { continue }
            do {
                try network.sendReliable(clients[index].message.bytes, to: connection)
            } catch {
                print("Client message overflowed; dropping the client\n")
                dropCrashedClient(index, network: &network)
                continue
            }
            clients[index].message.clear()
            clients[index].lastMessageTime = network.time
            // vkQuake's prespawn keeps sending until its last message has gone.
            if clients[index].prespawn.map({ $0.stage == .flush }) ?? true {
                clients[index].prespawn = nil
                clients[index].sendsSignon = false
            }
        }
        clearMuzzleFlashes(&machine.entities)
    }

    /// Drops a client from inside the send loop, as `SV_DropClient(true)` does.
    ///
    /// The connection is closed without goodbyes and the slot is reset, with its old frag count set to
    /// -999999 so that the next client in the slot announces its frags.
    ///
    /// - Parameters:
    ///   - index: The client's slot in `clients`.
    ///   - network: The network that closes the connection.
    private mutating func dropCrashedClient(_ index: Int, network: inout ServerNetwork) {
        if let connection = clients[index].connection { network.close(connection) }
        clients[index] = ClientSlot()
        clients[index].oldFrags = -999_999
    }

    /// Sends one client the frame's unreliable update, as `SV_SendClientDatagram` does.
    ///
    /// The update holds the time, the player's status and every visible entity, then the frame's sounds
    /// and particles if they fit under the client's largest unreliable message. That size, and the models and
    /// entities the client can be told about, come from its ``ClientSlot/limits``. Under the classic profile the
    /// size is WinQuake's `MAX_DATAGRAM`.
    ///
    /// - Parameters:
    ///   - index: The client's slot in `clients`; the player is entity `index + 1`.
    ///   - connection: The client's connection.
    ///   - network: The network that sends the datagram.
    ///   - machine: The virtual machine whose entities supply the update.
    /// - Returns: `false` if the connection is gone; otherwise, `true`.
    /// - Throws: `VirtualMachineError.Fault` when reading the entities faults.
    private mutating func sendDatagram(
        to index: Int, over connection: ConnectionID, network: inout ServerNetwork, machine: inout VirtualMachine
    ) throws(VirtualMachineError.Fault) -> Bool {
        var message = NetworkMessageWriter()
        message.write(ServerCommand.time.rawValue)
        message.writeFloat(Float(time))
        let entity = EntityID(index + 1)
        let limits = clients[index].limits
        try writeClientData(entity, to: &message, limits: limits, machine: &machine)
        try writeEntities(for: entity, to: &message, limits: limits, machine: machine)
        if message.count + datagram.count < limits.unreliableMessage { message.writeBytes(datagram.bytes) }
        // A loopback queue that is full drops the update, as WinQuake's does; only a closed
        // network connection fails.
        return network.sendUnreliable(message.bytes, to: connection) || connection == .loopback
    }

    /// Announces frag changes, then copies the broadcast reliable messages into every client's message, as
    /// `SV_UpdateToReliableMessages` does.
    ///
    /// The broadcast buffer is cleared afterwards.
    ///
    /// - Parameter machine: The virtual machine whose entities hold each player's frags.
    private mutating func updateToReliableMessages(machine: VirtualMachine) {
        for index in clients.indices {
            let frags = machine.entities[EntityID(index + 1), fields.frags]
            guard Float(clients[index].oldFrags) != frags else { continue }
            for other in clients.indices where clients[other].isActive {
                clients[other].message.write(ServerCommand.updateFrags.rawValue)
                clients[other].message.write(UInt8(index))
                clients[other].message.write(Int16(truncatingIfNeeded: frags.truncatedToInt32))
            }
            clients[index].oldFrags = frags.truncatedToInt32
        }
        for index in clients.indices where clients[index].isActive {
            clients[index].message.writeBytes(reliableDatagram.bytes)
        }
        reliableDatagram.clear()
    }

    /// Spawns a client's player in the level, as `Host_Spawn_f` does.
    ///
    /// QuakeC puts the player in the level (unless a saved game already did), then the client's message
    /// is replaced by what it needs to start playing: names, frags, colours, light styles, level totals,
    /// its view angle and status, and sign-on stage 3. Anything left of an extended profile's prespawn is
    /// abandoned. A client that has already spawned is refused with a console message.
    ///
    /// ```swift
    /// case "spawn": try spawnPlayer(index, machine: &machine)
    /// ```
    ///
    /// - Parameters:
    ///   - index: The client's slot in `clients`; the player is entity `index + 1`.
    ///   - machine: The virtual machine that runs QuakeC and holds the entities.
    /// - Throws: `VirtualMachineError.Fault` when a QuakeC function faults.
    mutating func spawnPlayer(_ index: Int, machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        guard !clients[index].isSpawned else { return print("Spawn not valid -- allready spawned\n") }
        let entity = EntityID(index + 1)
        if isLoadedGame {
            // Loaded games are fully set up already; the last client to connect unpauses.
            isPaused = false
        } else {
            try setUpPlayer(entity, index: index, machine: &machine)
        }
        clients[index].message = try spawnMessage(for: entity, machine: &machine)  // Anything queued is dropped.
        clients[index].sendsSignon = true
        clients[index].prespawn = nil
    }

    /// Sets up a new player's entity, as the new-player part of `Host_Spawn_f` does.
    ///
    /// The entity is cleared and given its colormap, team and name. The client's spawn parameters are
    /// copied into the QuakeC globals, then QuakeC's `ClientConnect` and `PutClientInServer` run.
    ///
    /// - Parameters:
    ///   - entity: The player's entity.
    ///   - index: The client's slot in `clients`.
    ///   - machine: The virtual machine that runs QuakeC and holds the entities.
    /// - Throws: `VirtualMachineError.Fault` when a QuakeC function faults.
    private mutating func setUpPlayer(_ entity: EntityID, index: Int, machine: inout VirtualMachine)
        throws(VirtualMachineError.Fault)
    {
        machine.entities.clear(entity)
        machine.entities[entity, fields.colormap] = Float(entity.index)
        machine.entities[entity, fields.team] = Float((clients[index].colors & 15) + 1)
        machine.entities[entity, fields.netName] = machine.strings.allocate(clients[index].name)
        for (variable, value) in zip(globals.spawnParameters, clients[index].spawnParameters) {
            machine.globals[variable] = value
        }
        setTime(&machine)
        machine.globals[globals.selfEntity] = entity
        try run(machine.globals[globals.clientConnect], machine: &machine)
        print("\(clients[index].name) entered the game\n")
        try run(machine.globals[globals.putClientInServer], machine: &machine)
    }

    /// Returns what a newly spawned client is told.
    ///
    /// The message holds the time, everyone's name, frags and colours, the light styles, the level totals
    /// (secrets and monsters, found and total, as stats 11 to 14), the player's view angle and status, and
    /// sign-on stage 3.
    ///
    /// - Parameters:
    ///   - entity: The new client's player entity.
    ///   - machine: The virtual machine whose entities and globals supply the values.
    /// - Returns: The message, ready to send reliably.
    /// - Throws: `VirtualMachineError.Fault` when reading the player's status faults.
    private mutating func spawnMessage(for entity: EntityID, machine: inout VirtualMachine)
        throws(VirtualMachineError.Fault) -> NetworkMessageWriter
    {
        var message = NetworkMessageWriter()
        message.write(ServerCommand.time.rawValue)
        message.writeFloat(Float(time))
        for (number, client) in clients.enumerated() {
            message.write(ServerCommand.updateName.rawValue)
            message.write(UInt8(number))
            message.writeString(bytes: NetworkMessage.bytes(of: client.name) ?? [])
            message.write(ServerCommand.updateFrags.rawValue)
            message.write(UInt8(number))
            message.write(Int16(truncatingIfNeeded: client.oldFrags))
            message.write(ServerCommand.updateColors.rawValue)
            message.write(UInt8(number))
            message.write(UInt8(truncatingIfNeeded: client.colors))
        }
        for style in 0..<LevelBuiltins.maximumLightStyles {
            message.write(ServerCommand.lightStyle.rawValue)
            message.write(UInt8(style))
            let pattern = levelBuiltins.lightStyles[style].map { try? machine.strings.bytes(of: $0) } ?? nil
            message.writeString(bytes: pattern ?? [])
        }
        let totals = [globals.totalSecrets, globals.totalMonsters, globals.foundSecrets, globals.killedMonsters]
        for (stat, total) in zip(UInt8(11)...14, totals) {
            message.write(ServerCommand.updateStat.rawValue)
            message.write(stat)
            message.write(machine.globals[total].truncatedToInt32)
        }
        let angles = machine.entities[entity, fields.angles]
        message.write(ServerCommand.setAngle.rawValue)
        message.writeAngle(converting: angles.x)
        message.writeAngle(converting: angles.y)
        message.writeAngle(converting: 0)
        try writeClientData(entity, to: &message, limits: clients[entity.index - 1].limits, machine: &machine)
        message.write(ServerCommand.signOnNumber.rawValue)
        message.write(UInt8(3))
        return message
    }
}
