// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake world.c (SV_LinkEdict, SV_TouchLinks) and sv_phys.c (SV_Impact).
import QuakeVM

extension ServerRuntime {
    /// Files the entity in the world again, then optionally runs the touch function of every trigger its new
    /// bounds overlap.
    ///
    /// This is WinQuake's `SV_LinkEdict` (`world.c`). Call it after changing an entity's origin or bounds,
    /// so that traces and trigger checks see it where it now is.
    ///
    /// ```swift
    /// try link(entity, touchingTriggers: true, machine: &machine)
    /// ```
    ///
    /// - Parameters:
    ///   - entity: The entity whose position or bounds changed.
    ///   - touchingTriggers: Whether to run the touch functions of the triggers the entity now overlaps.
    ///     Nothing runs for the world, a free entity or a non-solid one, which aren't filed in an area node.
    ///   - machine: The virtual machine whose entities are filed and whose progs run the touch functions.
    /// - Throws: `VirtualMachineError.Fault` when a progs touch function faults.
    mutating func link(
        _ entity: EntityID, touchingTriggers: Bool, machine: inout VirtualMachine
    ) throws(VirtualMachineError.Fault) {
        guard world.link(entity, in: &machine.entities), touchingTriggers else { return }
        try touchLinks(entity, node: 0, machine: &machine)
    }

    /// Runs the touch function of every trigger in the area tree that the entity overlaps.
    ///
    /// This is WinQuake's `SV_TouchLinks` (`world.c`). WinQuake walks each node's trigger list while touch
    /// functions run, so a touch that removed the next trigger crashed it. This walks a copy of the list and
    /// skips any trigger that a touch function removed or moved before its turn came. It then follows the
    /// node's children on each side of the splitting plane that the entity's absolute bounds reach.
    ///
    /// - Parameters:
    ///   - entity: The entity that touches the triggers, passed to each as `other`.
    ///   - index: The area node to search from; start with 0, the root.
    ///   - machine: The virtual machine whose progs run the touch functions.
    /// - Throws: `VirtualMachineError.Fault` when a progs touch function faults.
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

    /// Returns `true` if the absolute bounds of `first` and `second` overlap or touch; otherwise, `false`.
    ///
    /// - Parameters:
    ///   - first: One entity to test.
    ///   - second: The other entity to test.
    ///   - entities: The entity store holding both entities' absolute bounds.
    /// - Returns: Whether the two boxes overlap on every axis.
    private func overlaps(_ first: EntityID, _ second: EntityID, in entities: EntityStore) -> Bool {
        let firstMinimum = entities[first, fields.absoluteMinimum]
        let firstMaximum = entities[first, fields.absoluteMaximum]
        return !any(firstMinimum .> entities[second, fields.absoluteMaximum])
            && !any(firstMaximum .< entities[second, fields.absoluteMinimum])
    }

    /// Runs the touch function of each of two colliding entities, with the other entity as `other`.
    ///
    /// This is WinQuake's `SV_Impact` (`sv_phys.c`). An entity's touch function runs only if it has one and
    /// isn't `notSolid`. The `self` and `other` globals are restored afterwards.
    ///
    /// ```swift
    /// try impact(entity, hit, machine: &machine)
    /// ```
    ///
    /// - Parameters:
    ///   - first: One of the colliding entities; its touch function runs first.
    ///   - second: The other colliding entity.
    ///   - machine: The virtual machine whose progs run the touch functions.
    /// - Throws: `VirtualMachineError.Fault` when a progs touch function faults.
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
