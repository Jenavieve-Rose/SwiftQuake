// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake pr_cmds.c (PF_precache_*, PR_CheckEmptyString, PF_makestatic,
// PF_ambientsound) and sv_main.c (SV_ModelIndex).
import QuakeAssets
import QuakeFoundation

extension LevelBuiltins {
    /// Server message numbers written into the sign-on buffer (protocol.h).
    private enum SignonMessage: UInt8 {
        case spawnStatic = 20
        case spawnStaticSound = 29
    }

    /// PF_precache_model, PF_precache_sound and PF_precache_file. Each returns its argument.
    mutating func precache(_ builtin: Builtin, in machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        let reference = machine.globals.argument(0, as: StringReference.self)
        machine.globals.setReturnValue(reference)
        guard builtin != .precacheFile, builtin != .precacheFile2 else { return }
        guard !machine.isLevelActive else {
            throw .programError("PF_Precache_*: Precache can only be done in spawn functions")
        }
        // PR_CheckEmptyString compares a signed `char`, so a high-bit first byte is also rejected.
        let bytes = try machine.strings.bytes(of: reference)
        guard let first = bytes.first, Int8(bitPattern: first) > Int8(UInt8(ascii: " ")) else {
            throw .programError("Bad string")
        }
        let name = NetworkMessage.text(from: bytes)
        if builtin == .precacheModel || builtin == .precacheModel2 {
            guard !modelPrecache.contains(name) else { return }
            guard modelPrecache.count < limits.models.capacity else {
                throw .programError("PF_precache_model: overflow")
            }
            modelBounds.append(try loadBounds(of: name))
            modelPrecache.append(name)
        } else {
            guard !soundPrecache.contains(name) else { return }
            guard soundPrecache.count < limits.sounds.capacity else {
                throw .programError("PF_precache_sound: overflow")
            }
            soundPrecache.append(name)
        }
    }

    private func loadBounds(of path: String) throws(VirtualMachineError.Fault) -> BSPBounds? {
        guard let resources else { return nil }
        do {
            return try resources.modelBounds(at: path)
        } catch {
            throw .programError("Mod_ForName: \(path) not found or invalid: \(error)")
        }
    }

    /// PF_makestatic: describe the entity in the sign-on message, then free it. Under the extended profile the
    /// entity's state is queued instead, unless it is invisible (vkQuake's PF_sv_makestatic, ledger L04).
    mutating func makeStatic(in machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        let entity = try machine.entities.validated(machine.globals.argument(0))
        if profile.follows(.signonStatics) {
            let state = try entityState(of: entity, in: machine)
            if state.alpha != StaticEntityState.invisible { staticEntities.append(state) }
            return machine.freeEntity(entity)
        }
        let entities = machine.entities
        func number(_ field: EntityField<Float>?, _ name: String) throws(VirtualMachineError.Fault) -> Float {
            entities[entity, try require(field, name)]
        }
        let modelName = try machine.strings.string(entities[entity, try require(fields.model, "model")])
        signon.write(SignonMessage.spawnStatic.rawValue)
        signon.write(try Self.byte(Float(modelIndex(of: modelName))))
        signon.write(Self.byte(try number(fields.frame, "frame")))
        signon.write(Self.byte(try number(fields.colormap, "colormap")))
        signon.write(Self.byte(try number(fields.skin, "skin")))
        let origin = entities[entity, try require(fields.origin, "origin")]
        let angles = entities[entity, try require(fields.angles, "angles")]
        for axis in 0..<3 {
            try write { (writer: inout NetworkMessageWriter) throws(NetworkMessageError) in
                try writer.writeCoordinate(origin[axis])
                try writer.writeAngle(angles[axis])
            }
        }
        machine.freeEntity(entity)
    }

    /// PF_ambientsound: a looping sound at a fixed point. An unknown sample is skipped, as in C.
    mutating func ambientSound(in machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        let position = machine.globals.argument(0, as: SIMD3<Float>.self)
        let sample = try machine.strings.string(machine.globals.argument(1))
        let volume = machine.globals.argument(2, as: Float.self)
        let attenuation = machine.globals.argument(3, as: Float.self)
        guard let soundIndex = soundPrecache.firstIndex(of: sample) else { return }
        if profile.follows(.signonStatics) {
            return ambientSounds.append(
                AmbientSound(origin: position, soundIndex: soundIndex, volume: volume, attenuation: attenuation))
        }
        signon.write(SignonMessage.spawnStaticSound.rawValue)
        for axis in 0..<3 {
            try write { (writer: inout NetworkMessageWriter) throws(NetworkMessageError) in
                try writer.writeCoordinate(position[axis])
            }
        }
        signon.write(UInt8(truncatingIfNeeded: soundIndex))
        signon.write(Self.byte(volume * 255))
        signon.write(Self.byte(attenuation * 64))
    }

    /// SV_ModelIndex: the precache slot of a model name; the empty name is slot 0.
    private func modelIndex(of name: String) throws(VirtualMachineError.Fault) -> Int {
        guard !name.isEmpty else { return 0 }
        guard let index = modelPrecache.firstIndex(of: name) else {
            throw .programError("SV_ModelIndex: model \(name) not precached")
        }
        return index
    }

    private mutating func write(
        _ body: (inout NetworkMessageWriter) throws(NetworkMessageError) -> Void
    ) throws(VirtualMachineError.Fault) {
        do {
            try body(&signon)
        } catch {
            throw .programError("value cannot be written to the sign-on message")
        }
    }

    /// MSG_WriteByte of a float: converted to `int` as C passes it, then truncated to a byte.
    static func byte(_ value: Float) -> UInt8 {
        UInt8(truncatingIfNeeded: value.truncatedToInt32)
    }
}
