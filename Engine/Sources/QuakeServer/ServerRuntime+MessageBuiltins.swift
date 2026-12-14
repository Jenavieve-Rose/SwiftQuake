// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake pr_cmds.c (PF_sound, PF_bprint, PF_sprint, PF_centerprint,
// PF_stuffcmd, PF_particle, WriteDest, PF_Write*, PF_setspawnparms), sv_main.c (SV_StartSound,
// SV_StartParticle) and host.c (SV_BroadcastPrintf, Host_ClientCommands).
import QuakeFoundation
import QuakeVM

extension ServerRuntime {
    /// Returns the progs call's string arguments from `first` onwards, joined into one byte array.
    ///
    /// This is WinQuake's `PF_VarString` (`pr_cmds.c`), but it returns bytes instead of a C string, so
    /// high-bit characters reach the client unchanged.
    ///
    /// - Parameters:
    ///   - first: The index of the first argument to include.
    ///   - machine: The virtual machine holding the call's arguments and string table.
    /// - Returns: The bytes of each argument from `first` to the last, one after another.
    /// - Throws: `VirtualMachineError.Fault` when an argument isn't a valid string.
    private func variableBytes(from first: Int, machine: VirtualMachine) throws(VirtualMachineError.Fault) -> [UInt8] {
        var bytes: [UInt8] = []
        for index in first..<max(first, machine.argumentCount) {
            bytes += try machine.strings.bytes(of: machine.globals.argument(index))
        }
        return bytes
    }

    /// Starts a sound on an entity for every client, as the progs `sound` builtin.
    ///
    /// This is WinQuake's `PF_sound` (`pr_cmds.c`). It reads the progs arguments: entity, channel, sample
    /// name, volume (0 to 1, scaled to 0...255) and attenuation, then calls
    /// ``startSound(on:channel:sample:volume:attenuation:in:)``.
    ///
    /// - Parameter machine: The virtual machine holding the call's arguments.
    /// - Throws: `VirtualMachineError.Fault` when an argument is invalid, or the volume, attenuation or
    ///   channel is out of range.
    mutating func sound(machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        let entity = try machine.entities.validated(machine.globals.argument(0))
        let channel = Int(machine.globals.argument(1, as: Float.self).truncatedToInt32)
        let sample = try machine.strings.string(machine.globals.argument(2))
        let volume = Int((machine.globals.argument(3, as: Float.self) * 255).truncatedToInt32)
        let attenuation: Float = machine.globals.argument(4)
        try startSound(
            on: entity, channel: channel, sample: sample, volume: volume, attenuation: attenuation,
            in: machine.entities)
    }

    /// Queues a sound message in this frame's datagram, positioned at the entity's centre.
    ///
    /// This is WinQuake's `SV_StartSound` (`sv_main.c`). The volume and attenuation are sent only when they
    /// differ from the protocol defaults. The sound is dropped without error when the datagram is within 16
    /// bytes of full, and a sample missing from the sound precache prints a message and sends nothing.
    ///
    /// The datagram is shared by every client, so its size and the rest of the limits come from
    /// ``broadcastLimits``, the tightest of the clients'. Under the extended profile a sound or an entity whose
    /// number is past those limits is dropped without error, as vkQuake does for each client. The classic limits
    /// have WinQuake's datagram size and no limit on either number.
    ///
    /// ```swift
    /// try startSound(
    ///     on: entity, channel: 1, sample: "weapons/ax1.wav", volume: 255, attenuation: 1,
    ///     in: machine.entities)
    /// ```
    ///
    /// - Parameters:
    ///   - entity: The entity the sound comes from.
    ///   - channel: The sound channel, from 0 to 7.
    ///   - sample: The sound's name, which must be in the level's sound precache.
    ///   - volume: The loudness from 0 to 255.
    ///   - attenuation: How quickly the sound fades with distance, from 0 to 4.
    ///   - entities: The entity store the entity's origin and bounds are read from.
    /// - Throws: `VirtualMachineError.Fault.programError` when `volume`, `attenuation` or `channel` is out
    ///   of range.
    mutating func startSound(
        on entity: EntityID, channel: Int, sample: String, volume: Int, attenuation: Float, in entities: EntityStore
    ) throws(VirtualMachineError.Fault) {
        guard (0...255).contains(volume) else { throw .programError("SV_StartSound: volume = \(volume)") }
        guard attenuation >= 0 && attenuation <= 4 else {
            throw .programError("SV_StartSound: attenuation = \(attenuation)")
        }
        guard (0...7).contains(channel) else { throw .programError("SV_StartSound: channel = \(channel)") }
        let limits = broadcastLimits
        guard datagram.count <= limits.unreliableMessage - 16 else { return }
        guard let soundIndex = levelBuiltins.soundPrecache.dropFirst().firstIndex(of: sample) else {
            return print("SV_StartSound: \(sample) not precacheed\n")
        }
        // vkQuake sends no sound a client cannot name, nor one from an entity past its limit.
        guard soundIndex < limits.sounds && entity.index < limits.entities else { return }
        var present: SoundFieldFlags = []
        if volume != Int(QuakeProtocol.defaultSoundVolume) { present.insert(.volume) }
        if attenuation != QuakeProtocol.defaultSoundAttenuation { present.insert(.attenuation) }
        datagram.write(ServerCommand.sound.rawValue)
        datagram.write(UInt8(truncatingIfNeeded: present.rawValue))
        if present.contains(.volume) { datagram.write(UInt8(truncatingIfNeeded: volume)) }
        if present.contains(.attenuation) {
            datagram.write(UInt8(truncatingIfNeeded: (attenuation * 64).truncatedToInt32))
        }
        datagram.write(Int16(truncatingIfNeeded: entity.index << 3 | channel))
        datagram.write(UInt8(truncatingIfNeeded: soundIndex))
        let origin = entities[entity, fields.origin]
        let middle = entities[entity, fields.minimum] + entities[entity, fields.maximum]
        for axis in 0..<3 {
            datagram.writeCoordinate(converting: Float(Double(origin[axis]) + 0.5 * Double(middle[axis])))
        }
    }

    /// Queues a particle burst in this frame's datagram, as the progs `particle` builtin.
    ///
    /// This is WinQuake's `PF_particle` (`pr_cmds.c`) through `SV_StartParticle` (`sv_main.c`). The progs
    /// arguments are the origin, a direction, a palette colour and a particle count. Each direction axis is
    /// multiplied by 16 and clamped to -128...127 to fit a signed byte. Nothing is sent when the datagram is
    /// within 16 bytes of full, which is the unreliable message size of ``broadcastLimits``.
    ///
    /// - Parameter machine: The virtual machine holding the call's arguments.
    mutating func particle(machine: VirtualMachine) {
        guard datagram.count <= broadcastLimits.unreliableMessage - 16 else { return }
        let origin: SIMD3<Float> = machine.globals.argument(0)
        let direction: SIMD3<Float> = machine.globals.argument(1)
        let color = machine.globals.argument(2, as: Float.self).truncatedToInt32
        let count = machine.globals.argument(3, as: Float.self).truncatedToInt32
        datagram.write(ServerCommand.particle.rawValue)
        for axis in 0..<3 { datagram.writeCoordinate(converting: origin[axis]) }
        for axis in 0..<3 {
            let speed = min(max((direction[axis] * 16).truncatedToInt32, -128), 127)
            datagram.write(Int8(speed))
        }
        datagram.write(UInt8(truncatingIfNeeded: count))
        datagram.write(UInt8(truncatingIfNeeded: color))
    }

    /// Prints `text` on every client that is active and has spawned.
    ///
    /// This is WinQuake's `SV_BroadcastPrintf` (`host.c`). The text goes into each client's reliable message.
    ///
    /// - Parameter text: The bytes to print, sent unchanged.
    mutating func broadcastPrint(bytes text: [UInt8]) {
        for index in clients.indices where clients[index].isActive && clients[index].isSpawned {
            clients[index].message.write(ServerCommand.print.rawValue)
            clients[index].message.writeString(bytes: text)
        }
    }

    /// Prints `text` on every spawned client, converting it to the bytes the client's font expects.
    ///
    /// ```swift
    /// broadcastPrint("The server is shutting down\n")
    /// ```
    ///
    /// - Parameter text: The text to print. Characters with no Quake byte are sent as UTF-8.
    mutating func broadcastPrint(_ text: String) {
        broadcastPrint(bytes: NetworkMessage.bytes(of: text) ?? Array(text.utf8))
    }

    /// Prints the progs call's string arguments on every spawned client, as the progs `bprint` builtin.
    ///
    /// This is WinQuake's `PF_bprint` (`pr_cmds.c`).
    ///
    /// - Parameter machine: The virtual machine holding the call's arguments.
    /// - Throws: `VirtualMachineError.Fault` when an argument isn't a valid string.
    mutating func broadcastPrint(machine: VirtualMachine) throws(VirtualMachineError.Fault) {
        broadcastPrint(bytes: try variableBytes(from: 0, machine: machine))
    }

    /// Sends a print or centre-print message to one client.
    ///
    /// This is WinQuake's `PF_sprint` and `PF_centerprint` (`pr_cmds.c`). The first progs argument is the
    /// client's entity, and the string arguments after it are joined into the text. An entity that isn't a
    /// client prints "tried to sprint to a non-client" and sends nothing.
    ///
    /// - Parameters:
    ///   - command: The message to send, `print` for the console or `centerPrint` for the middle of the screen.
    ///   - machine: The virtual machine holding the call's arguments.
    /// - Throws: `VirtualMachineError.Fault` when an argument isn't a valid string.
    mutating func clientPrint(command: ServerCommand, machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        let number = machine.globals.argument(0, as: EntityID.self).index
        let text = try variableBytes(from: 1, machine: machine)
        guard (1...maxClients).contains(number) else { return print("tried to sprint to a non-client\n") }
        clients[number - 1].message.write(command.rawValue)
        clients[number - 1].message.writeString(bytes: text)
    }

    /// Sends console text for one client to run, as the progs `stuffcmd` builtin.
    ///
    /// This is WinQuake's `PF_stuffcmd` (`pr_cmds.c`) through `Host_ClientCommands` (`host.c`). The first
    /// progs argument is the client's entity and the second is the text.
    ///
    /// - Parameter machine: The virtual machine holding the call's arguments.
    /// - Throws: `VirtualMachineError.Fault.programError` when the first argument isn't a client, or a
    ///   fault when the text isn't a valid string.
    mutating func stuffCommand(machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        let number = machine.globals.argument(0, as: EntityID.self).index
        guard (1...maxClients).contains(number) else { throw .programError("Parm 0 not a client") }
        let text = try machine.strings.bytes(of: machine.globals.argument(1))
        clients[number - 1].message.write(ServerCommand.stuffText.rawValue)
        clients[number - 1].message.writeString(bytes: text)
    }

    /// Copies a client's spawn parameters into the progs globals `parm1` to `parm16`.
    ///
    /// This is WinQuake's `PF_setspawnparms` (`pr_cmds.c`). The first progs argument is the client's entity.
    ///
    /// - Parameter machine: The virtual machine holding the call's arguments and globals.
    /// - Throws: `VirtualMachineError.Fault.programError` when the argument isn't a client.
    mutating func setSpawnParameters(machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        let number = machine.globals.argument(0, as: EntityID.self).index
        guard (1...maxClients).contains(number) else { throw .programError("Entity is not a client") }
        for (variable, value) in zip(globals.spawnParameters, clients[number - 1].spawnParameters) {
            machine.globals[variable] = value
        }
    }
}
