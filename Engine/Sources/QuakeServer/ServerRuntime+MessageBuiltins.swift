// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake pr_cmds.c (PF_sound, PF_bprint, PF_sprint, PF_centerprint,
// PF_stuffcmd, PF_particle, WriteDest, PF_Write*, PF_setspawnparms), sv_main.c (SV_StartSound,
// SV_StartParticle) and host.c (SV_BroadcastPrintf, Host_ClientCommands).
import QuakeFoundation
import QuakeVM

extension ServerRuntime {
    /// `PF_VarString` as bytes, so high-bit characters reach the client unchanged.
    private func variableBytes(from first: Int, machine: VirtualMachine) throws(VirtualMachineError.Fault) -> [UInt8] {
        var bytes: [UInt8] = []
        for index in first..<max(first, machine.argumentCount) {
            bytes += try machine.strings.bytes(of: machine.globals.argument(index))
        }
        return bytes
    }

    /// PF_sound: starts a sound on an entity for every client.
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

    /// `SV_StartSound`: queues `svc_sound` in this frame's datagram, from the entity's center.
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

    /// PF_particle through `SV_StartParticle`: a particle burst in this frame's datagram.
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

    /// `SV_BroadcastPrintf`: prints on every spawned client.
    mutating func broadcastPrint(bytes text: [UInt8]) {
        for index in clients.indices where clients[index].isActive && clients[index].isSpawned {
            clients[index].message.write(ServerCommand.print.rawValue)
            clients[index].message.writeString(bytes: text)
        }
    }

    mutating func broadcastPrint(_ text: String) {
        broadcastPrint(bytes: NetworkMessage.bytes(of: text) ?? Array(text.utf8))
    }

    /// PF_bprint.
    mutating func broadcastPrint(machine: VirtualMachine) throws(VirtualMachineError.Fault) {
        broadcastPrint(bytes: try variableBytes(from: 0, machine: machine))
    }

    /// PF_sprint and PF_centerprint: prints to one client.
    mutating func clientPrint(command: ServerCommand, machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        let number = machine.globals.argument(0, as: EntityID.self).index
        let text = try variableBytes(from: 1, machine: machine)
        guard (1...maxClients).contains(number) else { return print("tried to sprint to a non-client\n") }
        clients[number - 1].message.write(command.rawValue)
        clients[number - 1].message.writeString(bytes: text)
    }

    /// PF_stuffcmd through `Host_ClientCommands`: console text for one client to run.
    mutating func stuffCommand(machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        let number = machine.globals.argument(0, as: EntityID.self).index
        guard (1...maxClients).contains(number) else { throw .programError("Parm 0 not a client") }
        let text = try machine.strings.bytes(of: machine.globals.argument(1))
        clients[number - 1].message.write(ServerCommand.stuffText.rawValue)
        clients[number - 1].message.writeString(bytes: text)
    }

    /// PF_setspawnparms: copies a client's spawn parameters into `parm1`–`parm16`.
    mutating func setSpawnParameters(machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        let number = machine.globals.argument(0, as: EntityID.self).index
        guard (1...maxClients).contains(number) else { throw .programError("Entity is not a client") }
        for (variable, value) in zip(globals.spawnParameters, clients[number - 1].spawnParameters) {
            machine.globals[variable] = value
        }
    }
}
