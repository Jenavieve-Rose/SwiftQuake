// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake world.c (SV_LinkEdict, SV_TouchLinks) and sv_phys.c (SV_Impact).
import QuakeVM

extension ServerRuntime {
    /// `SV_LinkEdict`: files the entity in the world, then optionally runs the touch function of
    /// every trigger its new bounds overlap.
    mutating func link(
        _ entity: EntityID, touchingTriggers: Bool, machine: inout VirtualMachine
    ) throws(VirtualMachineError.Fault) {
        guard world.link(entity, in: &machine.entities), touchingTriggers else { return }
        try touchLinks(entity, node: 0, machine: &machine)
    }

    /// `SV_TouchLinks`. WinQuake walks each node's trigger list while touch functions run, so a
    /// touch that removed the next trigger crashed it. This walks a copy of the list and skips
    /// any trigger that a touch function removed or moved before its turn came.
    private mutating func touchLinks(
        _ entity: EntityID, node index: Int, machine: inout VirtualMachine
    ) throws(VirtualMachineError.Fault) {
        for touch in world.areas.nodes[index].triggers where touch != entity {
            guard world.areas.isTrigger(touch, in: index), !machine.entities.isFree(touch) else { continue }
            let function = machine.entities[touch, fields.touch]
            guard !function.isNone, machine.entities[touch, fields.solid] == Float(SolidKind.trigger.rawValue)
            else { continue }
            guard overlaps(entity, touch, in: machine.entities) else { continue }
            setTime(&machine)
            noteTouch(of: touch, by: entity)
            try run(function, self: touch, other: entity, machine: &machine)
        }
        let node = world.areas.nodes[index]
        guard let axis = node.axis, let children = node.children else { return }
        if machine.entities[entity, fields.absoluteMaximum][axis] > node.distance {
            try touchLinks(entity, node: children.above, machine: &machine)
        }
        if machine.entities[entity, fields.absoluteMinimum][axis] < node.distance {
            try touchLinks(entity, node: children.below, machine: &machine)
        }
    }

    private func overlaps(_ first: EntityID, _ second: EntityID, in entities: EntityStore) -> Bool {
        let firstMinimum = entities[first, fields.absoluteMinimum]
        let firstMaximum = entities[first, fields.absoluteMaximum]
        return !any(firstMinimum .> entities[second, fields.absoluteMaximum])
            && !any(firstMaximum .< entities[second, fields.absoluteMinimum])
    }

    /// `SV_Impact`: two entities collided; each that is solid runs its touch function with the
    /// other as `other`.
    mutating func impact(_ first: EntityID, _ second: EntityID, machine: inout VirtualMachine)
        throws(VirtualMachineError.Fault)
    {
        let savedSelf = machine.globals[globals.selfEntity]
        let savedOther = machine.globals[globals.other]
        setTime(&machine)
        for (entity, other) in [(first, second), (second, first)] {
            let function = machine.entities[entity, fields.touch]
            guard !function.isNone, machine.entities[entity, fields.solid] != Float(SolidKind.notSolid.rawValue)
            else { continue }
            machine.globals[globals.selfEntity] = entity
            machine.globals[globals.other] = other
            noteTouch(of: entity, by: other)
            try run(function, machine: &machine)
        }
        machine.globals[globals.selfEntity] = savedSelf
        machine.globals[globals.other] = savedOther
    }
}
