// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake sv_main.c (SV_ConnectClient, SV_SendServerinfo,
// SV_SaveSpawnparms) and sv_user.c (SV_ReadClientMessage, SV_ReadClientMove).
import QuakeCommands
import QuakeFoundation
import QuakeNetworking
import QuakeVM

extension ServerRuntime {
    /// `SV_ConnectClient`: fills a slot for a new connection, asks QuakeC for fresh spawn
    /// parameters and sends the server info.
    mutating func connectClient(_ index: Int, machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        // A loaded game keeps the parameters the save gave the slot (SV_ConnectClient).
        let loadedParameters = clients[index].spawnParameters
        clients[index] = ClientSlot()
        clients[index].name = "unconnected"
        clients[index].isActive = true
        if isLoadedGame {
            clients[index].spawnParameters = loadedParameters
        } else {
            try run(machine.globals[globals.setNewParameters], machine: &machine)
            clients[index].spawnParameters = globals.spawnParameters.map { machine.globals[$0] }
        }
        try sendServerInfo(to: index, machine: machine)
    }

    /// `SV_SendServerinfo`: the version banner, protocol, precache lists, CD track and view
    /// entity, then sign-on stage 1. Under the extended profile the lists stop at the client's limits, and when
    /// the message would not fit vkQuake sends fewer precaches.
    mutating func sendServerInfo(to index: Int, machine: VirtualMachine) throws(VirtualMachineError.Fault) {
        guard levelBuiltins.profile.follows(.signonStatics) else {
            clients[index].limits = .classic
            return try sendServerInfo(to: index, limits: .classic, machine: machine)
        }
        var limits = ClientLimits.protocolFifteen(isLocal: clients[index].connection == .loopback)
        let canShrink = clients[index].message.isEmpty
        while true {
            let message = try serverInfo(for: index, limits: limits, machine: machine)
            if clients[index].message.count + message.count > limits.reliableMessage, canShrink,
                limits.shrinkPrecaches()
            {
                continue
            }
            clients[index].limits = limits
            return deliverServerInfo(message, to: index)
        }
    }

    private mutating func sendServerInfo(
        to index: Int, limits: ClientLimits, machine: VirtualMachine
    ) throws(VirtualMachineError.Fault) {
        deliverServerInfo(try serverInfo(for: index, limits: limits, machine: machine), to: index)
    }

    private mutating func deliverServerInfo(_ message: [UInt8], to index: Int) {
        clients[index].message.writeBytes(message)
        clients[index].sendsSignon = true
        clients[index].isSpawned = false
    }

    private func serverInfo(
        for index: Int, limits: ClientLimits, machine: VirtualMachine
    ) throws(VirtualMachineError.Fault) -> [UInt8] {
        var message = NetworkMessageWriter()
        message.write(ServerCommand.print.rawValue)
        message.writeString(bytes: [2] + Array("\nVERSION 1.09 SERVER (\(programCRC) CRC)".utf8))
        message.write(ServerCommand.serverInfo.rawValue)
        message.write(QuakeProtocol.version)
        message.write(UInt8(maxClients))
        let isDeathmatch = settings[.coop] == 0 && settings[.deathmatch] != 0
        message.write(isDeathmatch ? QuakeProtocol.deathmatchGame : QuakeProtocol.cooperativeGame)
        message.writeString(bytes: try machine.strings.bytes(of: machine.entities[.world, fields.message]))
        for model in levelBuiltins.modelPrecache.prefix(limits.models).dropFirst() {
            message.writeString(bytes: Array(model.utf8))
        }
        message.write(UInt8(0))
        for sound in levelBuiltins.soundPrecache.prefix(limits.sounds).dropFirst() {
            message.writeString(bytes: Array(sound.utf8))
        }
        message.write(UInt8(0))
        let track = UInt8(truncatingIfNeeded: machine.entities[.world, fields.sounds].truncatedToInt32)
        message.write(ServerCommand.cdTrack.rawValue)
        message.write(track)
        message.write(track)
        message.write(ServerCommand.setView.rawValue)
        message.write(Int16(index + 1))
        message.write(ServerCommand.signOnNumber.rawValue)
        message.write(UInt8(1))
        return message.bytes
    }

    /// `SV_SaveSpawnparms`: before a level change, QuakeC packs each player's items and health
    /// into the spawn parameters the next level starts them with.
    mutating func saveSpawnParameters(machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        serverFlags = machine.globals[globals.serverFlags]
        for index in clients.indices where clients[index].isActive {
            machine.globals[globals.selfEntity] = EntityID(index + 1)
            try run(machine.globals[globals.setChangeParameters], machine: &machine)
            clients[index].spawnParameters = globals.spawnParameters.map { machine.globals[$0] }
        }
    }

    /// `SV_ReadClientMessage`: runs every message the client sent since the last frame.
    /// Returns `false` when the client disconnected or sent something unreadable.
    mutating func readMessages(
        from index: Int, network: inout ServerNetwork, machine: inout VirtualMachine
    ) throws(VirtualMachineError.Fault) -> Bool {
        guard let connection = clients[index].connection else { return false }
        while true {
            let received: ChannelMessage
            switch network.receive(from: connection) {
            case .idle: return true
            case .closed:
                print("SV_ReadClientMessage: NET_GetMessage failed\n")
                return false
            case .message(let message): received = message
            }
            var reader = NetworkMessageReader(received.bytes)
            while !reader.isAtEnd {
                guard clients[index].isActive else { return false }
                guard let command = try? reader.read(Int8.self) else { return badRead() }
                switch ClientCommand(rawValue: UInt8(bitPattern: command)) {
                case .nop: break
                case .stringCommand:
                    guard let line = try? reader.readString() else { return badRead() }
                    try runClientCommand(line, from: index, machine: &machine)
                case .disconnect: return false
                case .move:
                    do {
                        try readMove(from: &reader, for: index, machine: &machine)
                    } catch {
                        return badRead()
                    }
                case .bad, nil:
                    print("SV_ReadClientMessage: unknown command char\n")
                    return false
                }
            }
        }
    }

    private mutating func badRead() -> Bool {
        print("SV_ReadClientMessage: badread\n")
        return false
    }

    /// `SV_ReadClientMove`: view angles, movement and buttons from a `clc_move`.
    private mutating func readMove(
        from reader: inout NetworkMessageReader, for index: Int, machine: inout VirtualMachine
    ) throws(NetworkMessageError) {
        _ = try reader.readFloat()  // The client's time, used only for ping.
        var angles = SIMD3<Float>.zero
        for axis in 0..<3 { angles[axis] = Float(Double(try reader.read(Int8.self)) * (360.0 / 256)) }
        let entity = EntityID(index + 1)
        machine.entities[entity, fields.viewAngle] = angles
        clients[index].command = MoveCommand(
            forward: Float(try reader.read(Int16.self)), side: Float(try reader.read(Int16.self)),
            up: Float(try reader.read(Int16.self)))
        let buttons = try reader.read(UInt8.self)
        machine.entities[entity, fields.attackButton] = Float(buttons & 1)
        machine.entities[entity, fields.jumpButton] = Float((buttons & 2) >> 1)
        let impulse = try reader.read(UInt8.self)
        if impulse != 0 { machine.entities[entity, fields.impulse] = Float(impulse) }
    }
}
