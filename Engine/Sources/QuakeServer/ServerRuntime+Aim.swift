// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake pr_cmds.c (PF_aim).
import QuakeFoundation
import QuakeVM

extension ServerRuntime {
    /// Runs the `aim` builtin, returning the direction to fire from an entity.
    ///
    /// This is WinQuake's `PF_aim` (`pr_cmds.c`). It keeps `v_forward` when a trace along it already
    /// hits a target that takes aim damage. Otherwise it bends the direction toward the target nearest
    /// to the line of fire, among those within `sv_aim` of it and in clear sight. The result is returned
    /// to the program as a vector, and `v_forward` is the answer when there is nothing to aim at.
    ///
    /// - Parameter machine: The virtual machine whose first builtin argument is the shooting entity,
    ///   and which receives the direction as the builtin's return value.
    /// - Throws: `VirtualMachineError.Fault` when the argument isn't a valid entity or a trace fails.
    mutating func aim(machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        let entities = machine.entities
        let shooter = try entities.validated(machine.globals.argument(0))
        let forward = machine.globals[globals.forward]
        var start = entities[shooter, fields.origin]
        start.z += 20
        // Try sending a trace straight.
        let straight = try world.move(
            from: start, minimum: .zero, maximum: .zero, to: CMath.multiplyAdd(start, 2048, forward), kind: .normal,
            passing: shooter, in: entities)
        if let hit = straight.entity, entities[hit, fields.takeDamage] == DamageKind.aim.rawValue,
            !isTeammate(shooter, hit, in: entities)
        {
            return machine.globals.setReturnValue(forward)
        }
        // Try all possible entities.
        var bestDistance = settings[.aim]
        var best: EntityID?
        for index in 1..<entities.count {
            let check = EntityID(index)
            guard entities[check, fields.takeDamage] == DamageKind.aim.rawValue, check != shooter,
                !isTeammate(shooter, check, in: entities)
            else { continue }
            let origin = entities[check, fields.origin]
            let middle = entities[check, fields.minimum] + entities[check, fields.maximum]
            var end = SIMD3<Float>.zero
            for axis in 0..<3 { end[axis] = Float(Double(origin[axis]) + 0.5 * Double(middle[axis])) }
            let distance = CMath.dot(CMath.normalized(end - start), forward)
            guard distance >= bestDistance else { continue }  // Too far to turn.
            let trace = try world.move(
                from: start, minimum: .zero, maximum: .zero, to: end, kind: .normal, passing: shooter, in: entities)
            if trace.entity == check {  // Can shoot at this one.
                bestDistance = distance
                best = check
            }
        }
        guard let best else { return machine.globals.setReturnValue(forward) }
        let direction = entities[best, fields.origin] - entities[shooter, fields.origin]
        var end = forward * CMath.dot(direction, forward)
        end.z = direction.z
        machine.globals.setReturnValue(CMath.normalized(end))
    }

    /// Returns `true` if teamplay keeps `shooter` from aiming at `target`; otherwise, `false`.
    ///
    /// The two are teammates when `teamplay` is on and both have the same positive `team` field.
    ///
    /// - Parameters:
    ///   - shooter: The entity that is aiming.
    ///   - target: The candidate target.
    ///   - entities: The entity store to read the `team` fields from.
    /// - Returns: Whether `target` is on `shooter`'s team.
    private func isTeammate(_ shooter: EntityID, _ target: EntityID, in entities: EntityStore) -> Bool {
        let team = entities[shooter, fields.team]
        return settings[.teamplay] != 0 && team > 0 && team == entities[target, fields.team]
    }
}
