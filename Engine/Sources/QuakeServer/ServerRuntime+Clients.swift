// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake sv_main.c (SV_ConnectClient, SV_SendServerinfo,
// SV_SaveSpawnparms) and sv_user.c (SV_ReadClientMessage, SV_ReadClientMove).
import QuakeCommands
import QuakeFoundation
import QuakeNetworking
import QuakeVM

extension ServerRuntime {
    /// Fills a slot for a new connection, asks QuakeC for fresh spawn parameters and sends the server info.
    ///
    /// This is WinQuake's `SV_ConnectClient` (`sv_main.c`). A loaded game keeps the spawn parameters its
    /// save gave the slot instead of asking for new ones.
    ///
    /// - Parameters:
    ///   - index: The slot number of the new client, counted from 0.
    ///   - machine: The virtual machine that runs `SetNewParms`.
    /// - Throws: `VirtualMachineError.Fault` when the program function or the server info fails.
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

    /// Sends a client the version banner, protocol, precache lists, CD track and view entity, then
    /// sign-on stage 1.
    ///
    /// This is WinQuake's `SV_SendServerinfo` (`sv_main.c`). The client is left not yet spawned.
    ///
    /// - Parameters:
    ///   - index: The client's slot number, counted from 0.
    ///   - machine: The virtual machine that holds the level's message and CD track.
    /// - Throws: `VirtualMachineError.Fault` when the level's message isn't a valid string.
    mutating func sendServerInfo(to index: Int, machine: VirtualMachine) throws(VirtualMachineError.Fault) {
        var message = NetworkMessageWriter()
        message.write(ServerCommand.print.rawValue)
        message.writeString(bytes: [2] + Array("\nVERSION 1.09 SERVER (\(programCRC) CRC)".utf8))
        message.write(ServerCommand.serverInfo.rawValue)
        message.write(QuakeProtocol.version)
        message.write(UInt8(maxClients))
        let isDeathmatch = settings[.coop] == 0 && settings[.deathmatch] != 0
        message.write(isDeathmatch ? QuakeProtocol.deathmatchGame : QuakeProtocol.cooperativeGame)
        message.writeString(bytes: try machine.strings.bytes(of: machine.entities[.world, fields.message]))
        for model in levelBuiltins.modelPrecache.dropFirst() { message.writeString(bytes: Array(model.utf8)) }
        message.write(UInt8(0))
        for sound in levelBuiltins.soundPrecache.dropFirst() { message.writeString(bytes: Array(sound.utf8)) }
        message.write(UInt8(0))
        let track = UInt8(truncatingIfNeeded: machine.entities[.world, fields.sounds].truncatedToInt32)
        message.write(ServerCommand.cdTrack.rawValue)
        message.write(track)
        message.write(track)
        message.write(ServerCommand.setView.rawValue)
        message.write(Int16(index + 1))
        message.write(ServerCommand.signOnNumber.rawValue)
        message.write(UInt8(1))
        clients[index].message.writeBytes(message.bytes)
        clients[index].sendsSignon = true
        clients[index].isSpawned = false
    }

    /// Saves each active player's spawn parameters before a level change.
    ///
    /// This is WinQuake's `SV_SaveSpawnparms` (`sv_main.c`). QuakeC packs the player's items and health
    /// into the parameters that the next level starts them with. The server flags are saved too.
    ///
    /// - Parameter machine: The virtual machine that runs `SetChangeParms` for each player.
    /// - Throws: `VirtualMachineError.Fault` when the program function fails.
    mutating func saveSpawnParameters(machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        serverFlags = machine.globals[globals.serverFlags]
        for index in clients.indices where clients[index].isActive {
            machine.globals[globals.selfEntity] = EntityID(index + 1)
            try run(machine.globals[globals.setChangeParameters], machine: &machine)
            clients[index].spawnParameters = globals.spawnParameters.map { machine.globals[$0] }
        }
    }

    /// Runs every message a client sent since the last frame.
    ///
    /// This is WinQuake's `SV_ReadClientMessage` (`sv_user.c`). Messages are no-ops, string commands,
    /// moves and disconnects; anything else is an error.
    ///
    /// - Parameters:
    ///   - index: The client's slot number, counted from 0.
    ///   - network: The server's network, which the messages are received from.
    ///   - machine: The virtual machine that the commands and moves act on.
    /// - Returns: `true` if the client is still connected; `false` if it disconnected or sent something
    ///   unreadable.
    /// - Throws: `VirtualMachineError.Fault` when a command that calls into the program fails.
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

    /// Prints that a message couldn't be read, and returns `false` so the caller drops the client.
    ///
    /// - Returns: Always `false`.
    private mutating func badRead() -> Bool {
        print("SV_ReadClientMessage: badread\n")
        return false
    }

    /// Reads a `clc_move` message into a client's movement command and its entity's fields.
    ///
    /// This is WinQuake's `SV_ReadClientMove` (`sv_user.c`). It sets the view angles, the attack and jump
    /// buttons and, when it isn't 0, the impulse.
    ///
    /// - Parameters:
    ///   - reader: The message to read from, positioned after the command byte.
    ///   - index: The client's slot number, counted from 0.
    ///   - machine: The virtual machine that holds the client's entity.
    /// - Throws: `NetworkMessageError` when the message ends early.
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
