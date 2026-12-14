// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake sv_main.c (SV_AddToFatPVS, SV_FatPVS, SV_WriteEntitiesToClient,
// SV_CleanupEnts, SV_CreateBaseline).
import QuakeAssets
import QuakeFoundation
import QuakeVM

extension ServerRuntime {
    /// Returns the visibility bits of every leaf that can be seen from any leaf within 8 units of `point`.
    ///
    /// This is WinQuake's `SV_FatPVS` (`sv_main.c`). The "fat" set is the union of the potentially visible
    /// sets of all the non-solid leaves the point's neighbourhood reaches, so an entity just round a corner
    /// from the viewer is still sent. Bit `n` of the result (byte `n >> 3`, bit `n & 7`) is set when leaf
    /// `n` is in the set, the same numbering ``writeEntities(for:to:limits:machine:)`` tests with each entity's
    /// touched leaves.
    ///
    /// ```swift
    /// let visible = try fatVisibility(from: origin + viewOffset)
    /// let seen = leaves.contains { visible[$0 >> 3] & (1 << ($0 & 7)) != 0 }
    /// ```
    ///
    /// - Parameter point: The viewer's eye position in world units.
    /// - Returns: A bit set with one bit for each visible leaf, `(visibleLeafCount + 31) >> 3` bytes long.
    /// - Throws: `VirtualMachineError.Fault.programError` when a leaf's visibility data can't be decoded.
    func fatVisibility(from point: SIMD3<Float>) throws(VirtualMachineError.Fault) -> [UInt8] {
        var bits = [UInt8](repeating: 0, count: (world.map.world.visibleLeafCount + 31) >> 3)
        try addVisibility(from: point, child: world.map.world.pointHullRoot, into: &bits)
        return bits
    }

    /// Adds to `bits` the visibility of every non-solid leaf within 8 units of `point` below `child`.
    ///
    /// This is WinQuake's `SV_AddToFatPVS` (`sv_main.c`). It walks the point hull's tree: when the point is
    /// more than 8 units to one side of a node's plane it follows only that side, and otherwise it visits
    /// both. At a non-solid leaf it ORs that leaf's potentially visible set into `bits`.
    ///
    /// - Parameters:
    ///   - point: The viewer's eye position in world units.
    ///   - child: The tree position to start from, normally the point hull's root.
    ///   - bits: The visibility bits to add to. Bytes past its end are ignored.
    /// - Throws: `VirtualMachineError.Fault.programError` when a leaf's visibility data can't be decoded.
    private func addVisibility(from point: SIMD3<Float>, child: BSPChild, into bits: inout [UInt8])
        throws(VirtualMachineError.Fault)
    {
        var child = child
        while true {
            switch child {
            case .leaf(let index):
                guard world.map.leaves[index].contents != .solid else { return }
                let visible: PotentiallyVisibleSet
                do {
                    visible = try world.map.potentiallyVisibleSet(fromLeaf: index)
                } catch {
                    throw .programError("SV_FatPVS: \(error)")
                }
                for (offset, byte) in visible.bits.enumerated() where offset < bits.count { bits[offset] |= byte }
                return
            case .node(let index):
                let node = world.map.nodes[index]
                let plane = world.map.planes[node.planeIndex]
                let distance = CMath.dot(point, plane.normal) - plane.distance
                if distance > 8 {
                    child = node.front
                } else if distance < -8 {
                    child = node.back
                } else {  // Go down both.
                    try addVisibility(from: point, child: node.front, into: &bits)
                    child = node.back
                }
            }
        }
    }

    /// Writes an update for every entity the client might see, with only the fields that differ from its baseline.
    ///
    /// This is `SV_WriteEntitiesToClient` (`sv_main.c`). The client's own entity is always sent. Any other
    /// entity is skipped unless it has a model and touches a leaf in the client's fat visibility set (see
    /// ``fatVisibility(from:)``). If fewer than 16 bytes of the client's largest unreliable message remain, it
    /// prints "packet overflow" and stops, leaving the rest of the entities out of this update.
    ///
    /// Under the extended profile an entity is also skipped when its number or its model is past the client's
    /// limits, as vkQuake does. The classic limits never skip one, and stop at WinQuake's datagram size.
    ///
    /// ```swift
    /// var message = NetworkMessageWriter()
    /// try writeEntities(for: entity, to: &message, limits: clients[index].limits, machine: machine)
    /// ```
    ///
    /// - Parameters:
    ///   - client: The entity of the client the update is for, whose eye position decides what is visible.
    ///   - message: The message to append the update records to.
    ///   - limits: What the client can take: its entity and model limits, and the size the message may reach.
    ///   - machine: The virtual machine whose entity store and strings are read.
    /// - Throws: `VirtualMachineError.Fault` when the visibility data or an entity's model name can't be read.
    mutating func writeEntities(
        for client: EntityID, to message: inout NetworkMessageWriter, limits: ClientLimits, machine: VirtualMachine
    ) throws(VirtualMachineError.Fault) {
        let entities = machine.entities
        let visible = try fatVisibility(from: entities[client, fields.origin] + entities[client, fields.viewOffset])
        for index in 1..<entities.count {
            let entity = EntityID(index)
            if entity != client {
                // Ignore entities without a visible model, and those outside the visible set.
                guard index < limits.entities, entities[entity, fields.modelIndex] != 0,
                    try !machine.strings.isEmpty(entities[entity, fields.model]),
                    entities[entity, fields.modelIndex] < Float(limits.models)
                else { continue }
                let leaves = world.touchedLeaves[entity] ?? []
                guard leaves.contains(where: { visible[$0 >> 3] & (1 << ($0 & 7)) != 0 }) else { continue }
            }
            if limits.unreliableMessage - message.count < 16 {
                print("packet overflow\n")
                return
            }
            writeUpdate(of: entity, to: &message, entities: entities)
        }
    }

    /// Writes one entity's update record, with only the fields that differ from its baseline.
    ///
    /// The record starts with a flag byte (and a second one when a flag above bit 7 is set), then the
    /// entity number as a byte, or as a 16-bit value when the entity number is 256 or more. Next come the
    /// model, frame, colormap, skin and effects as bytes, then each origin and angle that moved. An origin
    /// axis counts as changed when it differs from the baseline by more than 0.1 units; an angle when it
    /// isn't equal. Entities that move by stepping (monsters) are flagged to not interpolate.
    ///
    /// - Parameters:
    ///   - entity: The entity to describe.
    ///   - message: The message to append the record to.
    ///   - entities: The entity store to read the entity's current fields from.
    private func writeUpdate(of entity: EntityID, to message: inout NetworkMessageWriter, entities: EntityStore) {
        let baseline = baselines[entity] ?? EntityBaseline()
        let origin = entities[entity, fields.origin]
        let angles = entities[entity, fields.angles]
        var bits: UpdateFlags = []
        for axis in 0..<3 {
            let miss = origin[axis] - baseline.origin[axis]
            if Double(miss) < -0.1 || Double(miss) > 0.1 { bits.insert(UpdateFlags.originAxes[axis]) }
            if angles[axis] != baseline.angles[axis] { bits.insert(UpdateFlags.angleAxes[axis]) }
        }
        if entities.moveType(entity, fields) == .step { bits.insert(.noInterpolation) }  // Monsters don't lerp.
        let state = [fields.colormap, fields.skin, fields.frame, fields.effects, fields.modelIndex].map {
            entities[entity, $0]
        }
        let baseState = [baseline.colormap, baseline.skin, baseline.frame, baseline.effects, baseline.modelIndex]
        for (flag, (value, base)) in zip(
            [UpdateFlags.colormap, .skin, .frame, .effects, .model], zip(state, baseState)) where value != Float(base)
        {
            bits.insert(flag)
        }
        if entity.index >= 256 { bits.insert(.longEntity) }
        if bits.rawValue >= 256 { bits.insert(.moreBits) }
        message.write(UInt8(truncatingIfNeeded: bits.union(.signal).rawValue))
        if bits.contains(.moreBits) { message.write(UInt8(truncatingIfNeeded: bits.rawValue >> 8)) }
        if bits.contains(.longEntity) {
            message.write(Int16(truncatingIfNeeded: entity.index))
        } else {
            message.write(UInt8(truncatingIfNeeded: entity.index))
        }
        let byteFields: [(UpdateFlags, Float)] = [
            (.model, state[4]), (.frame, state[2]), (.colormap, state[0]), (.skin, state[1]), (.effects, state[3]),
        ]
        for (flag, value) in byteFields where bits.contains(flag) {
            message.write(UInt8(truncatingIfNeeded: value.truncatedToInt32))
        }
        for axis in 0..<3 {
            if bits.contains(UpdateFlags.originAxes[axis]) { message.writeCoordinate(converting: origin[axis]) }
            if bits.contains(UpdateFlags.angleAxes[axis]) { message.writeAngle(converting: angles[axis]) }
        }
    }

    /// Clears the muzzle flash effect from every entity, so that a flash lasts one frame.
    ///
    /// This is WinQuake's `SV_CleanupEnts` (`sv_main.c`).
    ///
    /// - Parameter entities: The entity store to edit; entity 0 (the world) is left alone.
    func clearMuzzleFlashes(_ entities: inout EntityStore) {
        for index in 1..<entities.count {
            let entity = EntityID(index)
            let effects = entities[entity, fields.effects].truncatedToInt32 & ~Int32(EntityEffects.muzzleFlash.rawValue)
            entities[entity, fields.effects] = Float(effects)
        }
    }

    /// Records what each entity looks like when the level starts, and keeps the messages that tell clients.
    ///
    /// This is WinQuake's `SV_CreateBaseline` (`sv_main.c`). Clients receive the baselines once, so later
    /// updates (see ``writeEntities(for:to:limits:machine:)``) need to carry only the differences. Free
    /// entities are skipped, and so are non-client entities with no model. A client entity gets the player
    /// model and its own number as its colormap.
    ///
    /// Under the classic profile the messages are added to the sign-on message, which is a fixed buffer in
    /// WinQuake, so a level that fills it stops with an error. Under the extended profile they go in
    /// ``prespawnBaselines``, which ``continuePrespawn(_:)`` sends ahead of the statics (ledger L04).
    ///
    /// - Parameter machine: The virtual machine whose entity store and strings are read.
    /// - Throws: `VirtualMachineError.Fault` when an entity's model name can't be read, when the model isn't
    ///   precached, or when the classic sign-on message is over its limit.
    mutating func createBaselines(machine: VirtualMachine) throws(VirtualMachineError.Fault) {
        let entities = machine.entities
        for index in 0..<entities.count {
            let entity = EntityID(index)
            guard !entities.isFree(entity) else { continue }
            let isClient = index > 0 && index <= maxClients
            if index > maxClients && entities[entity, fields.modelIndex] == 0 { continue }
            var baseline = EntityBaseline()
            baseline.origin = entities[entity, fields.origin]
            baseline.angles = entities[entity, fields.angles]
            baseline.frame = entities[entity, fields.frame].truncatedToInt32
            baseline.skin = entities[entity, fields.skin].truncatedToInt32
            baseline.colormap = isClient ? Int32(index) : 0
            let model = isClient ? "progs/player.mdl" : try machine.strings.string(entities[entity, fields.model])
            baseline.modelIndex = Int32(try modelIndex(of: model))
            baselines[entity] = baseline
            var signon = NetworkMessageWriter()
            signon.write(ServerCommand.spawnBaseline.rawValue)
            signon.write(Int16(truncatingIfNeeded: index))
            for value in [baseline.modelIndex, baseline.frame, baseline.colormap, baseline.skin] {
                signon.write(UInt8(truncatingIfNeeded: value))
            }
            for axis in 0..<3 {
                signon.writeCoordinate(converting: baseline.origin[axis])
                signon.writeAngle(converting: baseline.angles[axis])
            }
            if levelBuiltins.profile.follows(.signonStatics) {
                prespawnBaselines.append(signon.bytes)
            } else {
                levelBuiltins.signon.writeBytes(signon.bytes)
            }
        }
        // WinQuake's sign-on is a fixed buffer; SZ_GetSpace stops the level when it fills (sv_main.c, common.c).
        let signonLimit = levelBuiltins.limits.signon
        if signonLimit.overflow == .hostError && levelBuiltins.signon.count > signonLimit.capacity {
            throw .programError("SZ_GetSpace: overflow without allowoverflow set")
        }
    }
}
