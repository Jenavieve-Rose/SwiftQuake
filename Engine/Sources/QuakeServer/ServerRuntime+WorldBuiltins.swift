// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake pr_cmds.c (PF_traceline, PF_newcheckclient, PF_checkclient,
// PF_walkmove, PF_droptofloor, PF_aim, PF_findradius).
import Foundation
import QuakeAssets
import QuakeFoundation
import QuakeVM

extension ServerRuntime {
    /// Traces a line through the world and fills the `trace_*` globals (`PF_traceline`).
    ///
    /// QuakeC passes the start, the end, the move kind (the raw value of ``MoveKind``) and the entity to
    /// ignore, as arguments 0 to 3. A move kind that isn't valid is treated as `.normal`. The result is
    /// written to the `trace_allsolid`, `trace_startsolid`, `trace_fraction`, `trace_inwater`,
    /// `trace_inopen`, `trace_endpos`, `trace_plane_normal`, `trace_plane_dist` and `trace_ent` globals.
    ///
    /// - Parameter machine: The machine whose argument slots are read and whose globals receive the result.
    /// - Throws: `VirtualMachineError.Fault` when the ignored entity isn't a valid entity or the trace
    ///   faults.
    mutating func traceLine(machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        let kind = MoveKind(rawValue: machine.globals.argument(2, as: Float.self).truncatedToInt32) ?? .normal
        let passing = try machine.entities.validated(machine.globals.argument(3))
        let trace = try world.move(
            from: machine.globals.argument(0), minimum: .zero, maximum: .zero, to: machine.globals.argument(1),
            kind: kind, passing: passing, in: machine.entities)
        machine.globals[globals.traceAllSolid] = trace.allSolid ? 1 : 0
        machine.globals[globals.traceStartSolid] = trace.startSolid ? 1 : 0
        machine.globals[globals.traceFraction] = trace.fraction
        machine.globals[globals.traceInWater] = trace.inWater ? 1 : 0
        machine.globals[globals.traceInOpen] = trace.inOpen ? 1 : 0
        machine.globals[globals.traceEnd] = trace.endPosition
        machine.globals[globals.traceNormal] = trace.planeNormal
        machine.globals[globals.traceDistance] = trace.planeDistance
        machine.globals[globals.traceEntity] = trace.entity ?? .world
    }

    /// Returns a living client that `self` could see, so monsters wake (`PF_checkclient`).
    ///
    /// The client being checked changes at most every 0.1 seconds, and the visibility from its eyes is
    /// kept until then. The return value goes in the machine's return slot: the client's entity, or the
    /// world when that client is gone, dead, or out of sight of `self`'s view leaf.
    ///
    /// - Parameter machine: The machine whose `self` global names the viewer and which receives the
    ///   return value.
    /// - Throws: `VirtualMachineError.Fault` when `self` isn't a valid entity or the visibility lookup
    ///   faults.
    mutating func checkClient(machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        if time - lastCheckTime >= 0.1 {
            lastCheckedClient = try newCheckClient(after: lastCheckedClient, machine: machine)
            lastCheckTime = time
        }
        let client = EntityID(lastCheckedClient)
        let entities = machine.entities
        guard !entities.isFree(client), entities[client, fields.health] > 0 else {
            return machine.globals.setReturnValue(EntityID.world)
        }
        let viewer = try entities.validated(machine.globals[globals.selfEntity])
        let leaf = world.map.leafIndex(
            containing: entities[viewer, fields.origin] + entities[viewer, fields.viewOffset])
        guard checkVisibility?.contains(leaf: leaf) == true else {
            return machine.globals.setReturnValue(EntityID.world)
        }
        machine.globals.setReturnValue(client)
    }

    /// Returns the next living, targetable client after `previous`, and stores the visibility from its
    /// eyes (`PF_newcheckclient`).
    ///
    /// The search cycles through the client entities, and gives up on the starting one only after going
    /// all the way round. Free entities, dead ones and ones with the `notarget` flag are skipped. The
    /// result also replaces `checkVisibility`.
    ///
    /// - Parameters:
    ///   - previous: The entity number checked last; it is clamped to 1 through `maxClients`.
    ///   - machine: The machine whose entities are searched.
    /// - Returns: The entity number of the client chosen.
    /// - Throws: `VirtualMachineError.Fault` when the visibility set for the client's leaf can't be read.
    private mutating func newCheckClient(after previous: Int, machine: VirtualMachine)
        throws(VirtualMachineError.Fault) -> Int
    {
        let check = min(max(previous, 1), maxClients)
        var index = check == maxClients ? 1 : check + 1
        while true {
            if index == maxClients + 1 { index = 1 }
            let entity = EntityID(index)
            if index == check { break }
            if machine.entities.isFree(entity) || machine.entities[entity, fields.health] <= 0
                || machine.entities.flags(entity, fields).contains(.noTarget)
            {
                index += 1
                continue
            }
            break
        }
        let entity = EntityID(index)
        let eyes = machine.entities[entity, fields.origin] + machine.entities[entity, fields.viewOffset]
        do {
            checkVisibility = try world.map.potentiallyVisibleSet(fromLeaf: world.map.leafIndex(containing: eyes))
        } catch {
            throw .programError("PF_newcheckclient: \(error)")
        }
        return index
    }

    /// Steps `self` a distance along a yaw, if it stands on something, flies or swims (`PF_walkmove`).
    ///
    /// QuakeC passes the yaw in degrees and the distance in world units, as arguments 0 and 1. The return
    /// value is 1 when the step was made and 0 when it wasn't, including when the entity is in none of the
    /// on-ground, flying and swimming states. The `self` global is restored afterwards, because the move
    /// may run touch functions that change it.
    ///
    /// - Parameter machine: The machine whose globals supply the arguments and receive the return value.
    /// - Throws: `VirtualMachineError.Fault` when `self` isn't a valid entity or the move faults.
    mutating func performWalkMove(machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        let entity = try machine.entities.validated(machine.globals[globals.selfEntity])
        guard !machine.entities.flags(entity, fields).isDisjoint(with: [.onGround, .fly, .swim]) else {
            return machine.globals.setReturnValue(Float(0))
        }
        let yaw = Float(Double(machine.globals.argument(0, as: Float.self)) * Double.pi * 2 / 360)
        let distance = Double(machine.globals.argument(1, as: Float.self))
        let move = SIMD3(Float(cos(Double(yaw)) * distance), Float(sin(Double(yaw)) * distance), 0)
        let savedSelf = machine.globals[globals.selfEntity]
        let moved = try moveStep(entity, by: move, relink: true, machine: &machine)
        machine.globals.setReturnValue(moved ? Float(1) : 0)
        machine.globals[globals.selfEntity] = savedSelf
    }

    /// Drops `self` up to 256 units onto whatever is below it (`PF_droptofloor`).
    ///
    /// On success the entity moves to the end of the trace, is relinked without firing triggers, gets the
    /// on-ground flag and its ground entity, and the return value is 1. If the trace goes the whole way
    /// or starts and ends inside solid, nothing changes and the return value is 0.
    ///
    /// - Parameter machine: The machine whose `self` global names the entity and which receives the
    ///   return value.
    /// - Throws: `VirtualMachineError.Fault` when `self` isn't a valid entity or the trace or relink faults.
    mutating func dropToFloor(machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        let entity = try machine.entities.validated(machine.globals[globals.selfEntity])
        let origin = machine.entities[entity, fields.origin]
        let trace = try world.move(
            from: origin, minimum: machine.entities[entity, fields.minimum],
            maximum: machine.entities[entity, fields.maximum], to: origin - SIMD3(0, 0, 256), kind: .normal,
            passing: entity, in: machine.entities)
        guard trace.fraction != 1, !trace.allSolid else { return machine.globals.setReturnValue(Float(0)) }
        machine.entities[entity, fields.origin] = trace.endPosition
        try link(entity, touchingTriggers: false, machine: &machine)
        var flags = machine.entities.flags(entity, fields)
        flags.insert(.onGround)
        machine.entities.setFlags(flags, of: entity, fields)
        machine.entities[entity, fields.groundEntity] = trace.entity ?? .world
        machine.globals.setReturnValue(Float(1))
    }

    /// Returns the entities whose centres are within a radius of a point, linked through `chain`
    /// (`PF_findradius`).
    ///
    /// QuakeC passes the centre and the radius as arguments 0 and 1. Free entities and ones whose solid
    /// kind is `.notSolid` are skipped. Each entity found has its `chain` field set to the one found
    /// before it, so the return value, the last entity found, heads a list that runs back to the world.
    /// An entity's centre is its origin plus half the sum of its bounds.
    ///
    /// - Parameter machine: The machine whose globals supply the arguments and receive the return value.
    /// - Throws: `VirtualMachineError.Fault` as the builtin signature requires; this routine raises none
    ///   itself.
    mutating func findRadius(machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        let center: SIMD3<Float> = machine.globals.argument(0)
        let radius: Float = machine.globals.argument(1)
        var chain = EntityID.world
        for index in 1..<machine.entities.count {
            let entity = EntityID(index)
            guard !machine.entities.isFree(entity),
                machine.entities[entity, fields.solid] != Float(SolidKind.notSolid.rawValue)
            else { continue }
            let origin = machine.entities[entity, fields.origin]
            let middle = machine.entities[entity, fields.minimum] + machine.entities[entity, fields.maximum]
            var offset = SIMD3<Float>.zero
            for axis in 0..<3 {
                offset[axis] = Float(Double(center[axis]) - (Double(origin[axis]) + Double(middle[axis]) * 0.5))
            }
            guard CMath.length(offset) <= radius else { continue }
            machine.entities[entity, fields.chain] = chain
            chain = entity
        }
        machine.globals.setReturnValue(chain)
    }
}
