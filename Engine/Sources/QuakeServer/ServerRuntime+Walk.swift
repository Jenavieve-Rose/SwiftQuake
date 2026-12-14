// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake sv_phys.c (SV_Physics_Client, SV_CheckStuck, SV_CheckWater,
// SV_WallFriction, SV_TryUnstick, SV_WalkMove).
import QuakeAssets
import QuakeFoundation
import QuakeVM

extension ServerRuntime {
    /// Runs one frame of a connected client's physics (`SV_Physics_Client`).
    ///
    /// The order is `PlayerPreThink`, the movement for the player's move type, a relink that fires
    /// touched triggers, then `PlayerPostThink`. A slot with no connected client is skipped. Walking
    /// players also get the water check, gravity and the stuck check before the move.
    ///
    /// ```swift
    /// for client in 1...maxClients {
    ///     try runtime.runClientPhysics(EntityID(client), machine: &machine)
    /// }
    /// ```
    ///
    /// - Parameters:
    ///   - entity: The player's entity; its index minus one is the client slot.
    ///   - machine: The QuakeC machine whose entities and globals the physics reads and changes.
    /// - Throws: `VirtualMachineError.Fault` when QuakeC faults, or when the entity has a move type this
    ///   routine doesn't handle.
    mutating func runClientPhysics(_ entity: EntityID, machine: inout VirtualMachine) throws(VirtualMachineError.Fault)
    {
        guard clients[entity.index - 1].isActive else { return }  // Unconnected slot.
        setTime(&machine)
        machine.globals[globals.selfEntity] = entity
        try run(machine.globals[globals.playerPreThink], machine: &machine)
        checkVelocity(entity, machine: &machine)
        switch machine.entities.moveType(entity, fields) {
        case MoveType.none?:
            guard try runThink(entity, machine: &machine) else { return }
        case .walk:
            guard try runThink(entity, machine: &machine) else { return }
            if !checkWater(entity, machine: &machine)
                && !machine.entities.flags(entity, fields).contains(.waterJump)
            {
                addGravity(entity, machine: &machine)
            }
            try checkStuck(entity, machine: &machine)
            try walkMove(entity, machine: &machine)
        case .toss, .bounce:
            try runToss(entity, machine: &machine)
        case .fly:
            guard try runThink(entity, machine: &machine) else { return }
            try flyMove(entity, time: Float(frameTime), machine: &machine)
        case .noClip:
            guard try runThink(entity, machine: &machine) else { return }
            machine.entities[entity, fields.origin] = CMath.multiplyAdd(
                machine.entities[entity, fields.origin], Float(frameTime), machine.entities[entity, fields.velocity])
        default:
            throw .programError(
                "SV_Physics_client: bad movetype \(machine.entities[entity, fields.moveType].truncatedToInt32)")
        }
        try link(entity, touchingTriggers: true, machine: &machine)  // Call standard client pre-think.
        setTime(&machine)
        machine.globals[globals.selfEntity] = entity
        try run(machine.globals[globals.playerPostThink], machine: &machine)
    }

    /// Frees a player stuck inside something (`SV_CheckStuck`).
    ///
    /// A player that isn't stuck has its `oldorigin` updated. A stuck one goes back to its last good
    /// origin, or else to the first free spot found by trying offsets of -1 to 1 units in x and y at each
    /// height from 0 to 17 units above where it is. If none is free, the origin is left as it was and
    /// "player is stuck." is printed.
    ///
    /// - Parameters:
    ///   - entity: The player's entity.
    ///   - machine: The machine whose entities hold the player's origin and `oldorigin`.
    /// - Throws: `VirtualMachineError.Fault` when the collision test or the relink faults.
    private mutating func checkStuck(_ entity: EntityID, machine: inout VirtualMachine) throws(VirtualMachineError
        .Fault)
    {
        guard try world.isStuck(entity, in: machine.entities) else {
            machine.entities[entity, fields.oldOrigin] = machine.entities[entity, fields.origin]
            return
        }
        let origin = machine.entities[entity, fields.origin]
        machine.entities[entity, fields.origin] = machine.entities[entity, fields.oldOrigin]
        if try !world.isStuck(entity, in: machine.entities) {
            try link(entity, touchingTriggers: true, machine: &machine)
            return
        }
        for rise in 0..<18 {
            for x in -1...1 {
                for y in -1...1 {
                    machine.entities[entity, fields.origin] = origin + SIMD3(Float(x), Float(y), Float(rise))
                    if try !world.isStuck(entity, in: machine.entities) {
                        try link(entity, touchingTriggers: true, machine: &machine)
                        return
                    }
                }
            }
        }
        machine.entities[entity, fields.origin] = origin
        print("player is stuck.\n")
    }

    /// Sets the entity's `waterlevel` and `watertype` from how much of it is under water
    /// (`SV_CheckWater`).
    ///
    /// The level is 1 when the feet are under, 2 when the waist is and 3 when the eyes are. A point counts
    /// as under when its contents are water or anything denser.
    ///
    /// - Parameters:
    ///   - entity: The entity to test.
    ///   - machine: The machine whose entities supply the origin, bounds and view offset, and receive the
    ///     two fields.
    /// - Returns: `true` if the waist is under water (a level above 1); otherwise, `false`.
    mutating func checkWater(_ entity: EntityID, machine: inout VirtualMachine) -> Bool {
        let origin = machine.entities[entity, fields.origin]
        let minimum = machine.entities[entity, fields.minimum]
        let maximum = machine.entities[entity, fields.maximum]
        var level: Float = 0
        var type = BSPContents.empty
        let feet = world.pointContents(at: SIMD3(origin.x, origin.y, origin.z + minimum.z + 1))
        if feet.rawValue <= BSPContents.water.rawValue {
            type = feet
            level = 1
            let waist = Float(Double(origin.z) + Double(minimum.z + maximum.z) * 0.5)
            if world.pointContents(at: SIMD3(origin.x, origin.y, waist)).rawValue <= BSPContents.water.rawValue {
                level = 2
                let eyes = origin.z + machine.entities[entity, fields.viewOffset].z
                if world.pointContents(at: SIMD3(origin.x, origin.y, eyes)).rawValue <= BSPContents.water.rawValue {
                    level = 3
                }
            }
        }
        machine.entities[entity, fields.waterLevel] = level
        machine.entities[entity, fields.waterType] = Float(type.rawValue)
        return level > 1
    }

    /// Slows a player's slide along a wall it runs into head-on (`SV_WallFriction`).
    ///
    /// When the view direction faces the wall (the dot product of the wall's normal and the forward vector,
    /// plus 0.5, is negative), the velocity along the wall is scaled by 1 plus that value. Only `x` and `y`
    /// change.
    ///
    /// - Parameters:
    ///   - entity: The player whose velocity changes.
    ///   - trace: The trace that hit the wall; its `planeNormal` is the wall's normal.
    ///   - entities: The entity store holding the player's view angle and velocity.
    func wallFriction(_ entity: EntityID, trace: TraceResult, entities: inout EntityStore) {
        let forward = CMath.angleVectors(entities[entity, fields.viewAngle]).forward
        let facing = Float(Double(CMath.dot(trace.planeNormal, forward)) + 0.5)
        guard facing < 0 else { return }
        let velocity = entities[entity, fields.velocity]
        let side = velocity - trace.planeNormal * CMath.dot(trace.planeNormal, velocity)
        entities[entity, fields.velocity].x = side.x * (1 + facing)
        entities[entity, fields.velocity].y = side.y * (1 + facing)
    }

    /// Returns the result of a fly move after nudging a player caught on an edge (`SV_TryUnstick`).
    ///
    /// The player is pushed 2 units in each of eight horizontal directions in turn, then flown for 0.1
    /// seconds with the old horizontal velocity. The first try that ends more than 4 units from the start
    /// in x or y wins. If none does, the velocity is zeroed and the move counts as cornered.
    ///
    /// - Parameters:
    ///   - entity: The player to free.
    ///   - oldVelocity: The velocity from before the blocked move; only `x` and `y` are used.
    ///   - machine: The machine whose entities hold the player.
    /// - Returns: The fly move of the successful nudge, or one blocked as `.cornered` when all fail.
    /// - Throws: `VirtualMachineError.Fault` when a push or fly move faults.
    mutating func tryUnstick(
        _ entity: EntityID, oldVelocity: SIMD3<Float>, machine: inout VirtualMachine
    ) throws(VirtualMachineError.Fault) -> FlyMoveResult {
        let origin = machine.entities[entity, fields.origin]
        let nudges: [SIMD2<Float>] = [[2, 0], [0, 2], [-2, 0], [0, -2], [2, 2], [-2, 2], [2, -2], [-2, -2]]
        for nudge in nudges {
            _ = try pushEntity(entity, by: SIMD3(nudge.x, nudge.y, 0), machine: &machine)
            machine.entities[entity, fields.velocity] = SIMD3(oldVelocity.x, oldVelocity.y, 0)
            let result = try flyMove(entity, time: 0.1, machine: &machine)
            let moved = machine.entities[entity, fields.origin]
            if abs(origin.y - moved.y) > 4 || abs(origin.x - moved.x) > 4 { return result }
            machine.entities[entity, fields.origin] = origin  // Go back to the original position.
        }
        machine.entities[entity, fields.velocity] = .zero
        return FlyMoveResult(blocked: .cornered)
    }
}
