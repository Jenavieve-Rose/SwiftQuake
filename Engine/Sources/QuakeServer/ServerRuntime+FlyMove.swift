// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake sv_phys.c (SV_FlyMove).
import QuakeFoundation
import QuakeVM

extension ServerRuntime {
    /// What a fly move ran into (`SV_FlyMove`'s return value).
    struct MoveContacts: OptionSet, Sendable {
        let rawValue: Int

        static let floor = MoveContacts(rawValue: 1)
        /// A wall or a step.
        static let wall = MoveContacts(rawValue: 2)
        static let deadEnd = MoveContacts(rawValue: 4)
        /// Trapped in a solid, or out of planes to slide along.
        static let stuck: MoveContacts = [.floor, .wall]
        /// No direction is free.
        static let cornered: MoveContacts = [.floor, .wall, .deadEnd]
    }

    struct FlyMoveResult {
        var blocked: MoveContacts = []
        /// The last wall hit, for wall friction (`steptrace`).
        var wallTrace: TraceResult?
    }

    /// `SV_FlyMove`: moves for `time` seconds, sliding along up to five surfaces.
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

    /// Where the entity's box gets to moving by `offset` from where it is.
    private func traceBox(_ entity: EntityID, by offset: SIMD3<Float>, entities: EntityStore)
        throws(VirtualMachineError.Fault) -> TraceResult
    {
        let origin = entities[entity, fields.origin]
        return try world.move(
            from: origin, minimum: entities[entity, fields.minimum], maximum: entities[entity, fields.maximum],
            to: origin + offset, kind: .normal, passing: entity, in: entities)
    }

    /// Ends a fly move with the entity standing still. The wall already hit is kept.
    private func stop(
        _ entity: EntityID, _ result: FlyMoveResult, blocked: MoveContacts, machine: inout VirtualMachine
    ) -> FlyMoveResult {
        machine.entities[entity, fields.velocity] = .zero
        var stopped = result
        stopped.blocked = blocked
        return stopped
    }

    /// Records what the move ran into: a floor, which the entity may now stand on, or a wall.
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

    /// The new velocity after clipping against every plane hit so far: a velocity parallel to
    /// all of them, or along the crease of two. `nil` when no direction is free.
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
