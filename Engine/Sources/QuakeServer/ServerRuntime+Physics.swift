// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake sv_phys.c (SV_Physics, SV_CheckVelocity, SV_RunThink, ClipVelocity,
// SV_FlyMove, SV_AddGravity, SV_PushEntity). `host_frametime` and `sv.time` are doubles in C, and
// STOP_EPSILON and the 0.7 floor slope are double constants, so those expressions use Double.
import QuakeFoundation
import QuakeVM

extension ServerRuntime {
    /// `MAX_CLIP_PLANES`: the most surfaces one fly move slides along.
    static let maximumClipPlanes = 5
    /// `STEPSIZE`: the tallest step walking climbs.
    static let stepHeight: Float = 18
    /// A surface steeper than this is a wall; flatter is a floor.
    static let floorNormal = 0.7

    /// Runs one frame of server physics, as `SV_Physics` does.
    ///
    /// The frame runs QuakeC's `StartFrame`, then moves every entity in number order according to its
    /// move type, then advances the server clock by the frame time. While the `forceRetouch` global is
    /// non-zero, every entity is also relinked so that it touches triggers again; the global counts down
    /// by one each frame.
    ///
    /// ```swift
    /// try runPhysics(machine: &machine)
    /// ```
    ///
    /// - Parameter machine: The virtual machine that holds the entities and globals.
    /// - Throws: `VirtualMachineError.Fault` when QuakeC code faults, or when an entity has a move type
    ///   that physics doesn't know.
    mutating func runPhysics(machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        machine.globals[globals.selfEntity] = .world
        machine.globals[globals.other] = .world
        setTime(&machine)
        try run(machine.globals[globals.startFrame], machine: &machine)
        var index = 0
        while index < machine.entities.count {
            let entity = EntityID(index)
            index += 1
            guard !machine.entities.isFree(entity) else { continue }
            if machine.globals[globals.forceRetouch] != 0 {
                try link(entity, touchingTriggers: true, machine: &machine)
            }
            try runPhysics(of: entity, machine: &machine)
        }
        if machine.globals[globals.forceRetouch] != 0 { machine.globals[globals.forceRetouch] -= 1 }
        time += frameTime
    }

    /// Moves one entity by the physics its move type asks for.
    ///
    /// Clients (entity numbers 1 through `maxClients`) go to `runClientPhysics`. Other entities go to the
    /// pusher, think-only, no-clip, step or toss physics by move type.
    ///
    /// - Parameters:
    ///   - entity: The entity to move.
    ///   - machine: The virtual machine whose entities the move changes.
    /// - Throws: `VirtualMachineError.Fault` when QuakeC code faults, or a program error when the move type
    ///   isn't one physics handles.
    private mutating func runPhysics(of entity: EntityID, machine: inout VirtualMachine)
        throws(VirtualMachineError.Fault)
    {
        if entity.index > 0 && entity.index <= maxClients {
            return try runClientPhysics(entity, machine: &machine)
        }
        switch machine.entities.moveType(entity, fields) {
        case .push: try runPusher(entity, machine: &machine)
        case MoveType.none?: _ = try runThink(entity, machine: &machine)
        case .noClip: try runNoClip(entity, machine: &machine)
        case .step: try runStep(entity, machine: &machine)
        case .toss, .bounce, .fly, .flyMissile: try runToss(entity, machine: &machine)
        default:
            throw .programError(
                "SV_Physics: bad movetype \(machine.entities[entity, fields.moveType].truncatedToInt32)")
        }
    }

    /// Clears NaNs from an entity's velocity and origin and clamps each velocity axis, as `SV_CheckVelocity` does.
    ///
    /// A NaN is replaced by 0 and reported on the console with the entity's class name. Each velocity axis
    /// is then limited to plus or minus the maximum-velocity setting (`sv_maxvelocity`).
    ///
    /// ```swift
    /// checkVelocity(entity, machine: &machine)
    /// ```
    ///
    /// - Parameters:
    ///   - entity: The entity to check.
    ///   - machine: The virtual machine whose entities hold the velocity and origin.
    mutating func checkVelocity(_ entity: EntityID, machine: inout VirtualMachine) {
        var velocity = machine.entities[entity, fields.velocity]
        var origin = machine.entities[entity, fields.origin]
        let limit = settings[.maximumVelocity]
        for axis in 0..<3 {
            if velocity[axis].isNaN {
                print("Got a NaN velocity on \(className(of: entity, machine: machine))\n")
                velocity[axis] = 0
            }
            if origin[axis].isNaN {
                print("Got a NaN origin on \(className(of: entity, machine: machine))\n")
                origin[axis] = 0
            }
            if velocity[axis] > limit {
                velocity[axis] = limit
            } else if velocity[axis] < -limit {
                velocity[axis] = -limit
            }
        }
        machine.entities[entity, fields.velocity] = velocity
        machine.entities[entity, fields.origin] = origin
    }

    /// Returns the QuakeC class name of an entity, or an empty string when it has none.
    ///
    /// - Parameters:
    ///   - entity: The entity to name.
    ///   - machine: The virtual machine whose string table holds the name.
    /// - Returns: The text of the entity's `classname` field.
    func className(of entity: EntityID, machine: VirtualMachine) -> String {
        (try? machine.strings.string(machine.entities[entity, fields.className])) ?? ""
    }

    /// Runs an entity's think function if it is due by the end of this frame, as `SV_RunThink` does.
    ///
    /// The think is due when `nextThink` is positive and no later than the server time plus the frame
    /// time. The field is cleared before the call, so the function must set it again to think once more.
    /// The QuakeC globals `time`, `self` and `other` are set for the call, and a think time in the past
    /// is moved up to the current time.
    ///
    /// ```swift
    /// guard try runThink(entity, machine: &machine) else { return }
    /// ```
    ///
    /// - Parameters:
    ///   - entity: The entity that may think.
    ///   - machine: The virtual machine that runs the think function.
    /// - Returns: `true` if the entity still exists afterwards (including when it didn't think);
    ///   otherwise, `false`.
    /// - Throws: `VirtualMachineError.Fault` when the think function faults.
    mutating func runThink(_ entity: EntityID, machine: inout VirtualMachine) throws(VirtualMachineError.Fault) -> Bool
    {
        var thinkTime = machine.entities[entity, fields.nextThink]
        if thinkTime <= 0 || Double(thinkTime) > time + frameTime { return true }
        if Double(thinkTime) < time { thinkTime = Float(time) }  // Never think in the past.
        machine.entities[entity, fields.nextThink] = 0
        machine.globals[globals.time] = thinkTime
        machine.globals[globals.selfEntity] = entity
        machine.globals[globals.other] = .world
        try run(machine.entities[entity, fields.think], machine: &machine)
        return !machine.entities.isFree(entity)
    }

    /// Returns a velocity slid along a plane, as `ClipVelocity` does.
    ///
    /// The part of `velocity` that points into the plane is removed, scaled by `overbounce`, and any
    /// component that ends up smaller than 0.1 in size is set to 0. C also returns whether the plane was a
    /// floor or a wall; every caller ignores it.
    ///
    /// ```swift
    /// let slid = ServerRuntime.clipVelocity(velocity, normal: trace.planeNormal, overbounce: 1)
    /// ```
    ///
    /// - Parameters:
    ///   - velocity: The velocity to clip, in units per second.
    ///   - normal: The unit normal of the plane that was hit.
    ///   - overbounce: How much of the velocity into the plane to remove: 1 slides along the plane and
    ///     more than 1 bounces away from it.
    /// - Returns: The clipped velocity.
    static func clipVelocity(_ velocity: SIMD3<Float>, normal: SIMD3<Float>, overbounce: Float) -> SIMD3<Float> {
        let backoff = CMath.dot(velocity, normal) * overbounce
        var result = SIMD3<Float>.zero
        for axis in 0..<3 {
            result[axis] = velocity[axis] - normal[axis] * backoff
            if Double(result[axis]) > -0.1 && Double(result[axis]) < 0.1 { result[axis] = 0 }
        }
        return result
    }

    /// Pulls an entity's velocity down by one frame of gravity, as `SV_AddGravity` does.
    ///
    /// The pull is the gravity setting times the frame time, scaled by the entity's own `gravity` field
    /// when it has a non-zero one.
    ///
    /// - Parameters:
    ///   - entity: The entity to pull down.
    ///   - machine: The virtual machine whose entities hold the velocity.
    mutating func addGravity(_ entity: EntityID, machine: inout VirtualMachine) {
        var scale: Float = 1
        if let gravity = fields.gravity, machine.entities[entity, gravity] != 0 {
            scale = machine.entities[entity, gravity]
        }
        let fall = Double(scale * settings[.gravity]) * frameTime
        machine.entities[entity, fields.velocity].z = Float(Double(machine.entities[entity, fields.velocity].z) - fall)
    }

    /// Moves an entity by `push` without sliding, as `SV_PushEntity` does.
    ///
    /// The entity's box is traced along the push, so it stops at the first thing in the way. The entity
    /// is then linked with touches, and QuakeC's touch functions run for it and for whatever stopped it.
    /// The trace ignores monsters for `trigger` and `notSolid` entities and uses the missile trace kind for
    /// `flyMissile` movers.
    ///
    /// ```swift
    /// let trace = try pushEntity(entity, by: machine.entities[entity, fields.velocity] * scale, machine: &machine)
    /// guard trace.fraction != 1 else { return }
    /// ```
    ///
    /// - Parameters:
    ///   - entity: The entity to move.
    ///   - push: The distance to move, in world units.
    ///   - machine: The virtual machine whose entities the move changes.
    /// - Returns: The trace of the move: how far the entity got as a fraction of `push`, and what it hit.
    /// - Throws: `VirtualMachineError.Fault` when a touch function faults.
    mutating func pushEntity(
        _ entity: EntityID, by push: SIMD3<Float>, machine: inout VirtualMachine
    ) throws(VirtualMachineError.Fault) -> TraceResult {
        let entities = machine.entities
        let origin = entities[entity, fields.origin]
        let kind: MoveKind
        if entities.moveType(entity, fields) == .flyMissile {
            kind = .missile
        } else if [.trigger, .notSolid].contains(entities.solid(entity, fields)) {
            kind = .noMonsters
        } else {
            kind = .normal
        }
        let trace = try world.move(
            from: origin, minimum: entities[entity, fields.minimum], maximum: entities[entity, fields.maximum],
            to: origin + push, kind: kind, passing: entity, in: entities)
        machine.entities[entity, fields.origin] = trace.endPosition
        try link(entity, touchingTriggers: true, machine: &machine)
        if let other = trace.entity { try impact(entity, other, machine: &machine) }
        return trace
    }
}
