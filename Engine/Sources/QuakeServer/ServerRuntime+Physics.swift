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

    /// `SV_Physics`: `StartFrame`, then every entity's movement in number order, then the clock.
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

    private mutating func runPhysics(of entity: EntityID, machine: inout VirtualMachine)
        throws(VirtualMachineError.Fault)
    {
        if entity.index > 0 && entity.index <= Self.clientCount {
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

    /// `SV_CheckVelocity`: clear NaNs and clamp each axis to `sv_maxvelocity`.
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

    func className(of entity: EntityID, machine: VirtualMachine) -> String {
        (try? machine.strings.string(machine.entities[entity, fields.className])) ?? ""
    }

    /// `SV_RunThink`: runs the think function if it is due by the end of this frame. Returns
    /// whether the entity still exists.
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

    /// `ClipVelocity`: slides a velocity along a plane. (C also returns whether the plane was
    /// a floor or a wall; every caller ignores it.)
    static func clipVelocity(_ velocity: SIMD3<Float>, normal: SIMD3<Float>, overbounce: Float) -> SIMD3<Float> {
        let backoff = CMath.dot(velocity, normal) * overbounce
        var result = SIMD3<Float>.zero
        for axis in 0..<3 {
            result[axis] = velocity[axis] - normal[axis] * backoff
            if Double(result[axis]) > -0.1 && Double(result[axis]) < 0.1 { result[axis] = 0 }
        }
        return result
    }

    /// `SV_AddGravity`, scaled by the entity's own `gravity` field when it has a nonzero one.
    mutating func addGravity(_ entity: EntityID, machine: inout VirtualMachine) {
        var scale: Float = 1
        if let gravity = fields.gravity, machine.entities[entity, gravity] != 0 {
            scale = machine.entities[entity, gravity]
        }
        let fall = Double(scale * settings[.gravity]) * frameTime
        machine.entities[entity, fields.velocity].z = Float(Double(machine.entities[entity, fields.velocity].z) - fall)
    }

    /// `SV_PushEntity`: moves an entity by `push` without sliding, links it with touches and
    /// runs the impact with whatever stopped it.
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
