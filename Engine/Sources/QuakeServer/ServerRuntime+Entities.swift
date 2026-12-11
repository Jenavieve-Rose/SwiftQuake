// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake sv_main.c (SV_AddToFatPVS, SV_FatPVS, SV_WriteEntitiesToClient,
// SV_CleanupEnts, SV_CreateBaseline).
import QuakeAssets
import QuakeFoundation
import QuakeVM

extension ServerRuntime {
    /// `SV_FatPVS`: every leaf visible from any leaf within 8 units of the point, as bytes.
    func fatVisibility(from point: SIMD3<Float>) throws(VirtualMachineError.Fault) -> [UInt8] {
        var bits = [UInt8](repeating: 0, count: (world.map.world.visibleLeafCount + 31) >> 3)
        try addVisibility(from: point, child: world.map.world.pointHullRoot, into: &bits)
        return bits
    }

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

    /// `SV_WriteEntitiesToClient`: an update for every entity the client might see, with only
    /// the fields that differ from its baseline. Under the extended profile, entities and models past the
    /// client's limits are not sent, as vkQuake does.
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

    /// One entity's update record.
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

    /// `SV_CleanupEnts`: a muzzle flash lasts one frame.
    func clearMuzzleFlashes(_ entities: inout EntityStore) {
        for index in 1..<entities.count {
            let entity = EntityID(index)
            let effects = entities[entity, fields.effects].truncatedToInt32 & ~Int32(EntityEffects.muzzleFlash.rawValue)
            entities[entity, fields.effects] = Float(effects)
        }
    }

    /// `SV_CreateBaseline`: what each entity looks like when the level starts, sent in the
    /// sign-on message so updates need only the differences.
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
