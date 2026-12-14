// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake pr_cmds.c (PF_precache_*, PR_CheckEmptyString, PF_makestatic,
// PF_ambientsound) and sv_main.c (SV_ModelIndex).
import QuakeAssets
import QuakeFoundation

extension LevelBuiltins {
    /// Server message numbers written into the sign-on buffer (protocol.h).
    ///
    /// The sign-on buffer is what a client receives when it joins the level, so only messages that describe
    /// the level itself appear in it. The raw value is the byte that starts the message.
    ///
    /// These builtins write the messages only under the classic profile. Under the extended profile they queue
    /// the statics and sounds in ``LevelBuiltins/staticEntities`` and ``LevelBuiltins/ambientSounds``, and the
    /// server writes them for each client (ledger L04).
    private enum SignonMessage: UInt8 {
        /// Describes a static entity: a model with a frame, colormap, skin, origin and angles that never
        /// moves or thinks.
        case spawnStatic = 20

        /// Describes a looping sound at a fixed point: its position, sample, volume and attenuation.
        case spawnStaticSound = 29
    }

    /// Runs the precache builtins, each of which returns its argument.
    ///
    /// This covers PF_precache_model, PF_precache_sound and PF_precache_file. A model or sound name is
    /// added to the level's precache list unless it is already there; a file is accepted and ignored. A
    /// model's bounds are loaded at the same time. Precaching is only allowed while the level's spawn
    /// functions run.
    ///
    /// The lists' sizes come from the profile's ``LevelBuiltins/limits``, and the empty name in slot 0 counts:
    /// 256 models and 256 sounds under the classic profile, 8192 models and 2048 sounds under the extended one.
    ///
    /// - Parameters:
    ///   - builtin: Which precache builtin was called; the model, sound and file builtins and their
    ///     second forms are accepted.
    ///   - machine: The machine whose first argument is the name and whose return slot gets it back.
    /// - Throws: `programError` when the level is already running, the name is empty or starts with a space, a
    ///   control character or a byte above 127, the list is full or the model can't be loaded, and
    ///   `invalidString` when the name's offset is outside the string table.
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
            let brushModel = try loadBrushModel(name)
            if let brushModel {
                modelBounds.append(brushModel.world.cullingBounds)
            } else {
                modelBounds.append(try loadBounds(of: name))
            }
            brushModels[modelPrecache.count] = brushModel
            modelPrecache.append(name)
        } else {
            guard !soundPrecache.contains(name) else { return }
            guard soundPrecache.count < limits.sounds.capacity else {
                throw .programError("PF_precache_sound: overflow")
            }
            soundPrecache.append(name)
        }
    }

    /// Returns the brush model in a file, or `nil` when the file holds another kind of model.
    ///
    /// - Parameter path: The model's path in the game data.
    /// - Returns: The brush model, or `nil` for another kind of model or without a resource provider.
    /// - Throws: `programError` when the model can't be found or is invalid.
    private func loadBrushModel(_ path: String) throws(VirtualMachineError.Fault) -> BSPMap? {
        do {
            return try resources?.brushModel(at: path, profile: profile)
        } catch {
            throw .programError("Mod_ForName: \(path) not found or invalid: \(error)")
        }
    }

    /// Returns the bounds of a model file, or `nil` when the level has no resources to load it from.
    ///
    /// - Parameter path: The model's path in the game data.
    /// - Returns: The model's bounds, or `nil` without a resource provider.
    /// - Throws: `programError` when the model can't be found or is invalid.
    private func loadBounds(of path: String) throws(VirtualMachineError.Fault) -> BSPBounds? {
        guard let resources else { return nil }
        do {
            return try resources.modelBounds(at: path)
        } catch {
            throw .programError("Mod_ForName: \(path) not found or invalid: \(error)")
        }
    }

    /// Describes an entity to the clients that will join the level, then frees it.
    ///
    /// This is PF_makestatic. The first argument is the entity, which clients draw from then on as a static
    /// entity. Where the description goes depends on the profile:
    ///
    /// - Classic: The entity's model, frame, colormap, skin, origin and angles are written to the sign-on
    ///   buffer at once.
    /// - Extended: The entity's state is queued in ``LevelBuiltins/staticEntities`` instead, unless it is
    ///   invisible, and the server sends the queue to each client (PF_sv_makestatic in `vkQuake/pr_cmds.c`,
    ///   ledger L04).
    ///
    /// - Parameter machine: The machine whose first argument names the entity and whose entities hold its
    ///   fields.
    /// - Throws: `invalidEntity` for a bad entity number and `missingDefinition` when the program lacks a field
    ///   it needs. Under the classic profile also `invalidString` when the model's name can't be read, and
    ///   `programError` when the model wasn't precached or a value can't be written.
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

    /// Adds a looping sound at a fixed point to what a client receives when it joins the level.
    ///
    /// This is PF_ambientsound. An unknown sample is skipped, as in C. The arguments are the position (0),
    /// the sample name (1), the volume from 0 to 1 (2) and the attenuation (3). Where they go depends on the
    /// profile:
    ///
    /// - Classic: They are written to the sign-on buffer at once, as a coordinate for each axis, the sample's
    ///   precache index, the volume times 255 and the attenuation times 64.
    /// - Extended: They are queued unconverted in ``LevelBuiltins/ambientSounds``, and the server sends the
    ///   queue to each client (PF_sv_ambientsound in `vkQuake/pr_cmds.c`, ledger L04).
    ///
    /// - Parameter machine: The machine whose argument slots hold the position, sample, volume and
    ///   attenuation.
    /// - Throws: `invalidString` when the sample name can't be read, and under the classic profile
    ///   `programError` when a coordinate can't be written.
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

    /// Returns the precache slot of a model name; the empty name is slot 0.
    ///
    /// This is SV_ModelIndex.
    ///
    /// - Parameter name: The model's name.
    /// - Returns: The model's index in the precache list.
    /// - Throws: `programError` when the model wasn't precached.
    private func modelIndex(of name: String) throws(VirtualMachineError.Fault) -> Int {
        guard !name.isEmpty else { return 0 }
        guard let index = modelPrecache.firstIndex(of: name) else {
            throw .programError("SV_ModelIndex: model \(name) not precached")
        }
        return index
    }

    /// Runs a writer closure on the sign-on buffer, turning its failure into a QuakeC fault.
    ///
    /// - Parameter body: The code that writes to the buffer. It is called once, with the buffer.
    /// - Throws: `programError` when `body` throws a `NetworkMessageError`, such as a coordinate that
    ///   doesn't fit.
    private mutating func write(
        _ body: (inout NetworkMessageWriter) throws(NetworkMessageError) -> Void
    ) throws(VirtualMachineError.Fault) {
        do {
            try body(&signon)
        } catch {
            throw .programError("value cannot be written to the sign-on message")
        }
    }

    /// Returns a float as MSG_WriteByte writes it: converted to `int` as C passes it, then truncated to a
    /// byte.
    ///
    /// ```swift
    /// LevelBuiltins.byte(1.9)  // 1
    /// ```
    ///
    /// - Parameter value: The number to write.
    /// - Returns: The low eight bits of the number truncated toward zero.
    static func byte(_ value: Float) -> UInt8 {
        UInt8(truncatingIfNeeded: value.truncatedToInt32)
    }
}
