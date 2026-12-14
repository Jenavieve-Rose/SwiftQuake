// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake sv_move.c (SV_CheckBottom, SV_movestep, SV_StepDirection,
// SV_NewChaseDir, SV_CloseEnough, SV_MoveToGoal).
import Foundation
import QuakeAssets
import QuakeFoundation
import QuakeVM

extension ServerRuntime {
    /// Returns `true` if the ground under the entity's box is solid and level enough to stand on; otherwise,
    /// `false`.
    ///
    /// This is WinQuake's `SV_CheckBottom` (`sv_move.c`). The ground is good when the point just below each
    /// of the box's four bottom corners is solid. Failing that, it traces down from the middle and from each
    /// corner, up to two steps (``stepHeight``) below the box, and accepts the ground if the middle reaches
    /// it and no corner is more than one step lower than the middle.
    ///
    /// ```swift
    /// guard try hasGroundBelow(entity, machine: machine) else { /* The monster would fall. */ return false }
    /// ```
    ///
    /// - Parameters:
    ///   - entity: The entity whose box is checked.
    ///   - machine: The virtual machine whose entities are read.
    /// - Returns: Whether the entity can stand where it is.
    /// - Throws: `VirtualMachineError.Fault` when a world trace faults.
    func hasGroundBelow(_ entity: EntityID, machine: VirtualMachine) throws(VirtualMachineError.Fault) -> Bool {
        let entities = machine.entities
        let origin = entities[entity, fields.origin]
        let minimum = origin + entities[entity, fields.minimum]
        let maximum = origin + entities[entity, fields.maximum]
        // If all of the points under the corners are solid world, don't bother with the tougher checks.
        let corners = [(false, false), (false, true), (true, false), (true, true)].map { useX, useY in
            SIMD2(useX ? maximum.x : minimum.x, useY ? maximum.y : minimum.y)
        }
        let isAllSolid = corners.allSatisfy { corner in
            world.pointContents(at: SIMD3(corner.x, corner.y, minimum.z - 1)) == .solid
        }
        if isAllSolid { return true }
        // Check it for real: the middle must reach ground within two steps.
        let middleX = Float(Double(minimum.x + maximum.x) * 0.5)
        let middleY = Float(Double(minimum.y + maximum.y) * 0.5)
        let bottom = minimum.z - 2 * Self.stepHeight
        func trace(_ x: Float, _ y: Float) throws(VirtualMachineError.Fault) -> TraceResult {
            try world.move(
                from: SIMD3(x, y, minimum.z), minimum: .zero, maximum: .zero, to: SIMD3(x, y, bottom),
                kind: .noMonsters, passing: entity, in: entities)
        }
        let middleTrace = try trace(middleX, middleY)
        guard middleTrace.fraction != 1 else { return false }
        let middle = middleTrace.endPosition.z
        // The corners must be within a step of the middle.
        for corner in corners {
            let cornerTrace = try trace(corner.x, corner.y)
            if cornerTrace.fraction == 1 || middle - cornerTrace.endPosition.z > Self.stepHeight { return false }
        }
        return true
    }

    /// Tries to move a monster by `move`, returning whether it did.
    ///
    /// This is WinQuake's `SV_movestep` (`sv_move.c`). Walkers step up to 18 units (``stepHeight``) and must
    /// land on ground (see ``hasGroundBelow(_:machine:)``). A walker whose ground was partly pulled away
    /// (`partialGround`) may move on to try to recover or fall. Fliers and swimmers move straight, adjusting
    /// their height toward their enemy. When the move fails the entity keeps its old origin.
    ///
    /// ```swift
    /// let moved = try moveStep(entity, by: SIMD3(8, 0, 0), relink: true, machine: &machine)
    /// ```
    ///
    /// - Parameters:
    ///   - entity: The monster to move.
    ///   - move: The offset to move by, in world units.
    ///   - relink: Whether to file the entity in the world again, running trigger touch functions, after a
    ///     successful move.
    ///   - machine: The virtual machine whose entities are moved.
    /// - Returns: `true` if the entity moved; otherwise, `false`.
    /// - Throws: `VirtualMachineError.Fault` when a trace or a trigger's touch function faults.
    mutating func moveStep(
        _ entity: EntityID, by move: SIMD3<Float>, relink: Bool, machine: inout VirtualMachine
    ) throws(VirtualMachineError.Fault) -> Bool {
        let oldOrigin = machine.entities[entity, fields.origin]
        let flags = machine.entities.flags(entity, fields)
        if !flags.isDisjoint(with: [.swim, .fly]) {
            return try flyStep(entity, by: move, relink: relink, machine: &machine)
        }
        guard let trace = try stepDownTrace(entity, to: oldOrigin + move, machine: machine) else { return false }
        if trace.fraction == 1 {
            // If monster had the ground pulled out, go ahead and fall.
            guard flags.contains(.partialGround) else { return false }  // Walked off an edge.
            machine.entities[entity, fields.origin] = oldOrigin + move
            if relink { try link(entity, touchingTriggers: true, machine: &machine) }
            var updated = machine.entities.flags(entity, fields)
            updated.remove(.onGround)
            machine.entities.setFlags(updated, of: entity, fields)
            return true
        }
        // Check the point is on ground.
        machine.entities[entity, fields.origin] = trace.endPosition
        guard try hasGroundBelow(entity, machine: machine) else {
            if flags.contains(.partialGround) {
                // Entity had floor mostly pulled out from underneath it and is trying to correct.
                if relink { try link(entity, touchingTriggers: true, machine: &machine) }
                return true
            }
            machine.entities[entity, fields.origin] = oldOrigin
            return false
        }
        var updated = machine.entities.flags(entity, fields)
        updated.remove(.partialGround)
        machine.entities.setFlags(updated, of: entity, fields)
        machine.entities[entity, fields.groundEntity] = trace.entity ?? .world
        if relink { try link(entity, touchingTriggers: true, machine: &machine) }
        return true
    }

    /// Returns the trace that finds the ground a walking monster would step onto at `target`.
    ///
    /// This is the walking half of `SV_movestep`'s trace (`sv_move.c`). The box starts one step height above
    /// `target` and is pushed down two step heights. If it starts in a solid, it retries from `target`'s own
    /// height.
    ///
    /// - Parameters:
    ///   - entity: The monster whose box is traced.
    ///   - target: Where the monster's origin would end up, in world units.
    ///   - machine: The virtual machine whose entities are read.
    /// - Returns: The trace, or `nil` when the monster can't stand there at all.
    /// - Throws: `VirtualMachineError.Fault` when a world trace faults.
    private func stepDownTrace(_ entity: EntityID, to target: SIMD3<Float>, machine: VirtualMachine)
        throws(VirtualMachineError.Fault) -> TraceResult?
    {
        let minimum = machine.entities[entity, fields.minimum]
        let maximum = machine.entities[entity, fields.maximum]
        var start = target
        start.z += Self.stepHeight
        var end = start
        end.z -= Self.stepHeight * 2
        var trace = try world.move(
            from: start, minimum: minimum, maximum: maximum, to: end, kind: .normal, passing: entity,
            in: machine.entities)
        if trace.allSolid { return nil }
        if trace.startSolid {
            start.z -= Self.stepHeight
            trace = try world.move(
                from: start, minimum: minimum, maximum: maximum, to: end, kind: .normal, passing: entity,
                in: machine.entities)
            if trace.allSolid || trace.startSolid { return nil }
        }
        return trace
    }

    /// Tries to move a flying or swimming monster by `move`, returning whether it did.
    ///
    /// This is the flying and swimming half of `SV_movestep` (`sv_move.c`). The first attempt aims 8 units
    /// up or down toward the enemy's height (down when more than 40 units above it, up when less than 30);
    /// the second goes level. With no enemy only one attempt is made. A swimmer's move fails if it would
    /// leave the water.
    ///
    /// - Parameters:
    ///   - entity: The monster to move.
    ///   - move: The offset to move by, in world units.
    ///   - relink: Whether to file the entity in the world again after a successful move.
    ///   - machine: The virtual machine whose entities are moved.
    /// - Returns: `true` if the entity moved; otherwise, `false`.
    /// - Throws: `VirtualMachineError.Fault` when a trace or a trigger's touch function faults.
    private mutating func flyStep(
        _ entity: EntityID, by move: SIMD3<Float>, relink: Bool, machine: inout VirtualMachine
    ) throws(VirtualMachineError.Fault) -> Bool {
        let enemy = machine.entities[entity, fields.enemy]
        for attempt in 0..<2 {
            let origin = machine.entities[entity, fields.origin]
            var target = origin + move
            if attempt == 0 && enemy != .world {
                let height = origin.z - machine.entities[enemy, fields.origin].z
                if height > 40 { target.z -= 8 }
                if height < 30 { target.z += 8 }
            }
            let trace = try world.move(
                from: origin, minimum: machine.entities[entity, fields.minimum],
                maximum: machine.entities[entity, fields.maximum], to: target, kind: .normal, passing: entity,
                in: machine.entities)
            if trace.fraction == 1 {
                // A swimmer never leaves the water.
                if machine.entities.flags(entity, fields).contains(.swim)
                    && world.pointContents(at: trace.endPosition) == .empty
                {
                    return false
                }
                machine.entities[entity, fields.origin] = trace.endPosition
                if relink { try link(entity, touchingTriggers: true, machine: &machine) }
                return true
            }
            if enemy == .world { break }
        }
        return false
    }

    /// Turns a monster toward `yaw` and steps along it, returning whether the step succeeded.
    ///
    /// This is WinQuake's `SV_StepDirection` (`sv_move.c`). It sets the entity's ideal yaw, runs the
    /// `changeyaw` builtin, then calls ``moveStep(_:by:relink:machine:)``. A step taken while the monster is
    /// still facing more than 45 degrees away from its ideal yaw is undone, but still counts as a success.
    ///
    /// ```swift
    /// let stepped = try stepDirection(entity, yaw: 90, distance: 8, machine: &machine)
    /// ```
    ///
    /// - Parameters:
    ///   - entity: The monster to move.
    ///   - yaw: The direction to step in, in degrees.
    ///   - distance: How far to step, in world units.
    ///   - machine: The virtual machine whose entities are moved.
    /// - Returns: `true` if the step was possible; otherwise, `false`.
    /// - Throws: `VirtualMachineError.Fault` when a trace, the `changeyaw` builtin or a touch function faults.
    mutating func stepDirection(
        _ entity: EntityID, yaw: Float, distance: Float, machine: inout VirtualMachine
    ) throws(VirtualMachineError.Fault) -> Bool {
        machine.entities[entity, fields.idealYaw] = yaw
        try machine.performOwnBuiltin(.changeYaw)
        let radians = Float(Double(yaw) * Double.pi * 2 / 360)
        let move = SIMD3(
            Float(cos(Double(radians)) * Double(distance)), Float(sin(Double(radians)) * Double(distance)), 0)
        let oldOrigin = machine.entities[entity, fields.origin]
        let moved = try moveStep(entity, by: move, relink: false, machine: &machine)
        if moved {
            let delta = machine.entities[entity, fields.angles].y - machine.entities[entity, fields.idealYaw]
            if delta > 45 && delta < 315 {  // Not turned far enough, so don't take the step.
                machine.entities[entity, fields.origin] = oldOrigin
            }
        }
        try link(entity, touchingTriggers: true, machine: &machine)
        return moved
    }

    /// Steps `self` toward its goal, as the progs `movetogoal` builtin.
    ///
    /// This is WinQuake's `SV_MoveToGoal` (`sv_move.c`), which `pr_cmds.c` lists as the builtin. The progs
    /// argument is the distance to step. It does nothing but return 0 if the entity isn't on the ground,
    /// flying or swimming, and nothing at all if it has an enemy and the goal is within reach. Otherwise it
    /// picks a new direction when the step is blocked, and also about one time in four at random.
    ///
    /// - Parameter machine: The virtual machine holding the call's argument and the `self` global.
    /// - Throws: `VirtualMachineError.Fault` when `self` isn't a valid entity or a move faults.
    mutating func moveToGoal(machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        let entity = try machine.entities.validated(machine.globals[globals.selfEntity])
        let goal = machine.entities[entity, fields.goalEntity]
        let distance: Float = machine.globals.argument(0)
        guard !machine.entities.flags(entity, fields).isDisjoint(with: [.onGround, .fly, .swim]) else {
            return machine.globals.setReturnValue(Float(0))
        }
        // If the next step hits the enemy, return immediately.
        if machine.entities[entity, fields.enemy] != .world && isClose(entity, to: goal, within: distance, machine) {
            return
        }
        // Bump around: C's `||` skips the step when the random draw already chose a new direction.
        if machine.random.next() & 3 == 1 {
            return try newChaseDirection(entity, toward: goal, distance: distance, machine: &machine)
        }
        let yaw = machine.entities[entity, fields.idealYaw]
        if try !stepDirection(entity, yaw: yaw, distance: distance, machine: &machine) {
            try newChaseDirection(entity, toward: goal, distance: distance, machine: &machine)
        }
    }

    /// Returns `true` if the goal's box is within `distance` of the entity's box on every axis; otherwise,
    /// `false`.
    ///
    /// This is WinQuake's `SV_CloseEnough` (`sv_move.c`). It compares absolute bounds.
    ///
    /// - Parameters:
    ///   - entity: The moving entity.
    ///   - goal: The entity it is heading for.
    ///   - distance: How far apart the boxes may be on each axis, in world units.
    ///   - machine: The virtual machine whose entities are read.
    /// - Returns: Whether the boxes are close enough.
    private func isClose(_ entity: EntityID, to goal: EntityID, within distance: Float, _ machine: VirtualMachine)
        -> Bool
    {
        let entities = machine.entities
        for axis in 0..<3 {
            if entities[goal, fields.absoluteMinimum][axis] > entities[entity, fields.absoluteMaximum][axis] + distance
            {
                return false
            }
            if entities[goal, fields.absoluteMaximum][axis] < entities[entity, fields.absoluteMinimum][axis] - distance
            {
                return false
            }
        }
        return true
    }
}
