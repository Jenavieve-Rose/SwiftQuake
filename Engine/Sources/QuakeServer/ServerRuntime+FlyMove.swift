// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake sv_phys.c (SV_FlyMove).
import QuakeFoundation
import QuakeVM

extension ServerRuntime {
    /// What a fly move ran into, as the flags `SV_FlyMove` returns in `sv_phys.c`.
    ///
    /// ``flyMove(_:time:machine:)`` reports these in ``FlyMoveResult/blocked``. A single move can set
    /// several: ``stuck`` and ``cornered`` are combinations that mean the entity couldn't move at all.
    /// The raw values (1, 2 and 4) are the bits WinQuake's progs code sees.
    ///
    /// ```swift
    /// let result = try flyMove(entity, time: Float(frameTime), machine: &machine)
    /// if result.blocked.contains(.floor) { /* The entity landed on something. */ }
    /// ```
    struct MoveContacts: OptionSet, Sendable {
        /// The flags as the number WinQuake uses.
        let rawValue: Int

        /// The move hit a surface that faces mostly upward, so the entity may be standing on it.
        static let floor = MoveContacts(rawValue: 1)

        /// A wall or a step.
        static let wall = MoveContacts(rawValue: 2)

        /// The move ended in a corner where the entity couldn't slide in any direction.
        static let deadEnd = MoveContacts(rawValue: 4)

        /// Trapped in a solid, or out of planes to slide along.
        static let stuck: MoveContacts = [.floor, .wall]

        /// No direction is free.
        static let cornered: MoveContacts = [.floor, .wall, .deadEnd]
    }

    /// What ``flyMove(_:time:machine:)`` reports: the surfaces it hit, and the last wall.
    ///
    /// The caller uses ``blocked`` to decide whether an entity landed or hit something, and ``wallTrace``
    /// for the extra friction WinQuake applies when a walking player slides along a wall.
    struct FlyMoveResult {
        /// The kinds of surface the move ran into.
        var blocked: MoveContacts = []

        /// The last wall hit, for wall friction (`steptrace`).
        var wallTrace: TraceResult?
    }

    /// Moves an entity along its velocity for `time` seconds, sliding along the surfaces it hits.
    ///
    /// This is WinQuake's `SV_FlyMove` (`sv_phys.c`). It makes up to four attempts (`numbumps`). Each one
    /// traces the entity's box along its velocity, moves it as far as it got, and then calls
    /// ``impact(_:_:machine:)`` so the progs `touch` functions run. The velocity is then clipped against
    /// every plane hit since the entity last moved, up to ``maximumClipPlanes``. The move ends early when
    /// the entity is stuck in a solid, when it has no free direction (the velocity is set to zero), when the
    /// clipped velocity turns against the original (also zero, to stop oscillation in corners), or when an
    /// impact function removes the entity.
    ///
    /// ```swift
    /// let result = try flyMove(entity, time: Float(frameTime), machine: &machine)
    /// if result.blocked.contains(.wall) { /* Apply wall friction using result.wallTrace. */ }
    /// ```
    ///
    /// - Parameters:
    ///   - entity: The entity to move. Its `origin` and `velocity` fields are updated.
    ///   - time: How long to move for, in seconds.
    ///   - machine: The virtual machine whose entities are moved and whose progs run the touch functions.
    /// - Returns: The kinds of surface hit, and the trace of the last wall. It is discardable.
    /// - Throws: `VirtualMachineError.Fault` when a trace reports a hit with no entity, or when a progs
    ///   touch function faults.
    @discardableResult
    mutating func flyMove(_ entity: EntityID, time: Float, machine: inout VirtualMachine)
        throws(VirtualMachineError.Fault) -> FlyMoveResult
    {
        var result = FlyMoveResult()
        var originalVelocity = machine.entities[entity, fields.velocity]
        let primalVelocity = originalVelocity
        var planes: [SIMD3<Float>] = []
        var timeLeft = time
        for _ in 0..<4 {
            let velocity = machine.entities[entity, fields.velocity]
            if velocity == .zero { break }
            let trace = try traceBox(entity, by: timeLeft * velocity, entities: machine.entities)
            if trace.allSolid {  // Entity is trapped in another solid.
                return stop(entity, result, blocked: .stuck, machine: &machine)
            }
            if trace.fraction > 0 {  // Covered some distance.
                machine.entities[entity, fields.origin] = trace.endPosition
                originalVelocity = velocity
                planes.removeAll()
            }
            if trace.fraction == 1 { break }  // Moved the entire distance.
            guard let hit = trace.entity else { throw .programError("SV_FlyMove: !trace.ent") }
            noteContact(of: entity, with: hit, trace: trace, result: &result, entities: &machine.entities)
            try impact(entity, hit, machine: &machine)
            if machine.entities.isFree(entity) { break }  // Removed by the impact function.
            timeLeft -= timeLeft * trace.fraction
            guard planes.count < Self.maximumClipPlanes else {  // This shouldn't really happen.
                return stop(entity, result, blocked: .stuck, machine: &machine)
            }
            planes.append(trace.planeNormal)
            guard let newVelocity = Self.slide(originalVelocity, along: planes, current: velocity) else {
                return stop(entity, result, blocked: .cornered, machine: &machine)
            }
            machine.entities[entity, fields.velocity] = newVelocity
            // If the velocity turned against the original, stop dead to avoid tiny oscillations
            // in corners.
            if CMath.dot(newVelocity, primalVelocity) <= 0 {
                machine.entities[entity, fields.velocity] = .zero
                return result
            }
        }
        return result
    }

    /// Returns where the entity's box gets to when it moves by `offset` from where it is.
    ///
    /// The trace uses the entity's own bounds and ignores the entity itself and anything it owns.
    ///
    /// - Parameters:
    ///   - entity: The entity whose origin and bounding box are traced.
    ///   - offset: The move to attempt, in world units.
    ///   - entities: The entity store the world is traced against.
    /// - Returns: The trace: how far the box got, where it ended, and what it hit.
    /// - Throws: `VirtualMachineError.Fault` when the world trace faults.
    private func traceBox(_ entity: EntityID, by offset: SIMD3<Float>, entities: EntityStore)
        throws(VirtualMachineError.Fault) -> TraceResult
    {
        let origin = entities[entity, fields.origin]
        return try world.move(
            from: origin, minimum: entities[entity, fields.minimum], maximum: entities[entity, fields.maximum],
            to: origin + offset, kind: .normal, passing: entity, in: entities)
    }

    /// Returns `result` with `blocked` set, after setting the entity's velocity to zero.
    ///
    /// The wall trace already in `result` is kept.
    ///
    /// - Parameters:
    ///   - entity: The entity to stop.
    ///   - result: The result so far.
    ///   - blocked: The contacts to report, such as ``MoveContacts/stuck``.
    ///   - machine: The virtual machine whose entity store is edited.
    /// - Returns: The final result of the fly move.
    private func stop(
        _ entity: EntityID, _ result: FlyMoveResult, blocked: MoveContacts, machine: inout VirtualMachine
    ) -> FlyMoveResult {
        machine.entities[entity, fields.velocity] = .zero
        var stopped = result
        stopped.blocked = blocked
        return stopped
    }

    /// Records what the move ran into: a floor, which the entity may now stand on, or a wall.
    ///
    /// A surface counts as a floor when its normal's `z` is above ``floorNormal``. If the thing hit is a
    /// BSP-solid entity (the world or a brush model), the entity is also marked on the ground and its
    /// ground entity is set to `hit`. A surface with a normal `z` of exactly 0 counts as a wall, and the
    /// trace is kept as the result's wall trace.
    ///
    /// - Parameters:
    ///   - entity: The entity that moved.
    ///   - hit: The entity the trace hit.
    ///   - trace: The trace of the move, whose plane normal says what kind of surface it was.
    ///   - result: The result to add the contacts to.
    ///   - entities: The entity store whose flags and ground entity are edited.
    private func noteContact(
        of entity: EntityID, with hit: EntityID, trace: TraceResult, result: inout FlyMoveResult,
        entities: inout EntityStore
    ) {
        if Double(trace.planeNormal.z) > Self.floorNormal {
            result.blocked.insert(.floor)
            if entities.solid(hit, fields) == .bsp {
                var flags = entities.flags(entity, fields)
                flags.insert(.onGround)
                entities.setFlags(flags, of: entity, fields)
                entities[entity, fields.groundEntity] = hit
            }
        }
        if trace.planeNormal.z == 0 {
            result.blocked.insert(.wall)
            result.wallTrace = trace
        }
    }

    /// Returns the new velocity after clipping against every plane hit so far.
    ///
    /// The result is the original velocity clipped against one plane so that it doesn't point into any of
    /// the others. If no single plane does that and exactly two have been hit, the result runs along the
    /// crease between them, scaled by how much of `current` points along it.
    ///
    /// - Parameters:
    ///   - original: The velocity the entity had when it last covered some distance.
    ///   - planes: The normals of the planes hit since then.
    ///   - current: The entity's velocity at the start of this attempt.
    /// - Returns: The new velocity, or `nil` when no direction is free.
    private static func slide(
        _ original: SIMD3<Float>, along planes: [SIMD3<Float>], current: SIMD3<Float>
    ) -> SIMD3<Float>? {
        for (index, plane) in planes.enumerated() {
            let clipped = clipVelocity(original, normal: plane, overbounce: 1)
            let isClear = planes.indices.allSatisfy { other in
                other == index || CMath.dot(clipped, planes[other]) >= 0
            }
            if isClear { return clipped }
        }
        guard planes.count == 2 else { return nil }
        let direction = CMath.cross(planes[0], planes[1])
        return direction * CMath.dot(direction, current)
    }
}
