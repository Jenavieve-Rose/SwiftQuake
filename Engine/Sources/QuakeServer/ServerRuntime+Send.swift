// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake sv_main.c (SV_SendClientDatagram, SV_UpdateToReliableMessages,
// SV_SendClientMessages) and host_cmd.c (Host_Spawn_f).
import QuakeFoundation
import QuakeNetworking
import QuakeVM

extension ServerRuntime {
    /// `SV_SendClientMessages`: the unreliable update to each spawned client, then any reliable
    /// message the channel can take.
    mutating func sendClientMessages(channel: inout LoopbackChannel, machine: inout VirtualMachine)
        throws(VirtualMachineError.Fault)
    {
        updateToReliableMessages(machine: machine)
        for index in clients.indices where clients[index].isActive {
            if clients[index].isSpawned {
                try sendDatagram(to: index, channel: &channel, machine: &machine)
            } else if !clients[index].sendsSignon {
                continue  // Waiting for the client; no keepalive is needed on a loopback.
            }
            guard !clients[index].message.isEmpty, channel.canSendReliable(from: .server) else { continue }
            do {
                try channel.sendReliable(clients[index].message.bytes, from: .server)
            } catch {
                print("Client message overflowed; dropping the client\n")
                clients[index] = ClientSlot()
                continue
            }
            clients[index].message.clear()
            clients[index].sendsSignon = false
        }
        clearMuzzleFlashes(&machine.entities)
    }

    /// `SV_SendClientDatagram`: the time, the player's status and every visible entity, then
    /// the frame's sounds and particles if they fit.
    private mutating func sendDatagram(to index: Int, channel: inout LoopbackChannel, machine: inout VirtualMachine)
        throws(VirtualMachineError.Fault)
    {
        var message = NetworkMessageWriter()
        message.write(ServerCommand.time.rawValue)
        message.writeFloat(Float(time))
        let entity = EntityID(index + 1)
        try writeClientData(entity, to: &message, machine: &machine)
        try writeEntities(for: entity, to: &message, machine: machine)
        if message.count + datagram.count < QuakeProtocol.maximumDatagram { message.writeBytes(datagram.bytes) }
        _ = channel.sendUnreliable(message.bytes, from: .server)
    }

    /// `SV_UpdateToReliableMessages`: announces frag changes, then copies the broadcast
    /// reliable messages into every client's message.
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

    /// Host_Spawn_f: QuakeC puts the player in the level, then the client gets names, frags,
    /// colors, light styles, level totals, its view angle and status, and sign-on stage 3.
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
    }

    /// Host_Spawn_f's new-player part: a fresh edict, the spawn parameters, `ClientConnect` and
    /// `PutClientInServer`.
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

    /// What a newly spawned client is told: the time, everyone's name, frags and colors, the
    /// light styles, the level totals, its view angle and status, and sign-on stage 3.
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
        try writeClientData(entity, to: &message, machine: &machine)
        message.write(ServerCommand.signOnNumber.rawValue)
        message.write(UInt8(3))
        return message
    }
}
