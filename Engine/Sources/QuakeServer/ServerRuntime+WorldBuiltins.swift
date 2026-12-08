// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake pr_cmds.c (PF_traceline, PF_newcheckclient, PF_checkclient,
// PF_walkmove, PF_droptofloor, PF_aim, PF_findradius).
import Foundation
import QuakeAssets
import QuakeFoundation
import QuakeVM

extension ServerRuntime {
    /// PF_traceline: traces a line from `self`'s point of view and fills the `trace_*` globals.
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

    /// PF_checkclient: a living client `self` could see, so monsters wake. The client checked
    /// changes at most every 0.1 seconds; its view leaf's visibility is kept until then.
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

    /// PF_newcheckclient: the next living, targetable client after `check`, cycling, and the
    /// visibility from its eyes.
    private mutating func newCheckClient(after previous: Int, machine: VirtualMachine)
        throws(VirtualMachineError.Fault) -> Int
    {
        let check = min(max(previous, 1), Self.clientCount)
        var index = check == Self.clientCount ? 1 : check + 1
        while true {
            if index == Self.clientCount + 1 { index = 1 }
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

    /// PF_walkmove: steps `self` a distance along a yaw, if it stands on something or flies.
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

    /// PF_droptofloor: drops `self` up to 256 units onto whatever is below.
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

    /// PF_findradius: every non-solid-not entity whose center is within a radius, linked
    /// through `chain`, most recent first.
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
