// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake sv_user.c (SV_ClientThink, SV_AirMove, SV_UserFriction,
// SV_Accelerate, SV_AirAccelerate, DropPunchAngle, SV_WaterMove, SV_WaterJump) and view.c
// (V_CalcRoll). `host_frametime` is a double, so the speed updates that use it round once.
import QuakeFoundation
import QuakeVM

/// The player being moved and the command moving it, shared by the steps of `SV_ClientThink`
/// as WinQuake shares them through file globals.
private struct PlayerMove {
    let entity: EntityID
    let command: MoveCommand
    let isOnGround: Bool
    /// `wishdir` and `wishspeed`.
    var wishDirection = SIMD3<Float>.zero
    var wishSpeed: Float = 0
}

extension ServerRuntime {
    /// `SV_ClientThink`: turns the player's view into body angles and moves it by its command.
    mutating func think(client index: Int, machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        let entity = EntityID(index + 1)
        guard machine.entities.moveType(entity, fields) != MoveType.none else { return }
        var move = PlayerMove(
            entity: entity, command: clients[index].command,
            isOnGround: machine.entities.flags(entity, fields).contains(.onGround))
        dropPunchAngle(entity, &machine.entities)
        guard machine.entities[entity, fields.health] > 0 else { return }
        let viewAngles = machine.entities[entity, fields.viewAngle] + machine.entities[entity, fields.punchAngle]
        var angles = machine.entities[entity, fields.angles]
        angles.z = roll(for: angles, velocity: machine.entities[entity, fields.velocity]) * 4
        if machine.entities[entity, fields.fixAngle] == 0 {
            angles.x = -viewAngles.x / 3
            angles.y = viewAngles.y
        }
        machine.entities[entity, fields.angles] = angles
        if machine.entities.flags(entity, fields).contains(.waterJump) {
            return waterJump(entity, &machine.entities)
        }
        if machine.entities[entity, fields.waterLevel] >= 2 && machine.entities.moveType(entity, fields) != .noClip {
            return waterMove(move, &machine.entities)
        }
        try airMove(&move, machine: &machine)
    }

    /// `V_CalcRoll`: the sideways lean, from the side speed against `cl_rollspeed`.
    private func roll(for angles: SIMD3<Float>, velocity: SIMD3<Float>) -> Float {
        var side = CMath.dot(velocity, CMath.angleVectors(angles).right)
        let sign: Float = side < 0 ? -1 : 1
        side = abs(side)
        let value = settings[.rollAngle]
        side = side < settings[.rollSpeed] ? side * value / settings[.rollSpeed] : value
        return side * sign
    }

    /// `DropPunchAngle`: the view kick decays by 10 degrees a second.
    private func dropPunchAngle(_ entity: EntityID, _ entities: inout EntityStore) {
        let punch = entities[entity, fields.punchAngle]
        let direction = CMath.normalized(punch)
        let length = max(Float(Double(CMath.length(punch)) - 10 * frameTime), 0)
        entities[entity, fields.punchAngle] = direction * length
    }

    /// `SV_WaterJump`: keeps the jump's push until it times out or the player leaves the water.
    private func waterJump(_ entity: EntityID, _ entities: inout EntityStore) {
        if time > Double(entities[entity, fields.teleportTime]) || entities[entity, fields.waterLevel] == 0 {
            var flags = entities.flags(entity, fields)
            flags.remove(.waterJump)
            entities.setFlags(flags, of: entity, fields)
            entities[entity, fields.teleportTime] = 0
        }
        let push = entities[entity, fields.moveDirection]
        entities[entity, fields.velocity].x = push.x
        entities[entity, fields.velocity].y = push.y
    }

    /// `SV_WaterMove`: swimming, with water friction and sinking when idle.
    private func waterMove(_ move: PlayerMove, _ entities: inout EntityStore) {
        let entity = move.entity
        let (forward, right, _) = CMath.angleVectors(entities[entity, fields.viewAngle])
        var wish = forward * move.command.forward + right * move.command.side
        if move.command.forward == 0 && move.command.side == 0 && move.command.up == 0 {
            wish.z -= 60  // Drift towards bottom.
        } else {
            wish.z += move.command.up
        }
        var wishSpeed = CMath.length(wish)
        let maximumSpeed = settings[.maximumSpeed]
        if wishSpeed > maximumSpeed {
            wish *= maximumSpeed / wishSpeed
            wishSpeed = maximumSpeed
        }
        wishSpeed = Float(Double(wishSpeed) * 0.7)
        // Water friction.
        var velocity = entities[entity, fields.velocity]
        let speed = CMath.length(velocity)
        var newSpeed: Float = 0
        if speed != 0 {
            newSpeed = max(Float(Double(speed) - frameTime * Double(speed) * Double(settings[.friction])), 0)
            velocity *= newSpeed / speed
        }
        defer { entities[entity, fields.velocity] = velocity }
        // Water acceleration.
        guard wishSpeed != 0 else { return }
        let addSpeed = wishSpeed - newSpeed
        guard addSpeed > 0 else { return }
        let direction = CMath.normalized(wish)
        let accelerate = min(Float(Double(settings[.acceleration] * wishSpeed) * frameTime), addSpeed)
        velocity += accelerate * direction
    }

    /// `SV_AirMove`: walking, jumping and flying: friction and acceleration on the ground,
    /// limited acceleration in the air.
    private mutating func airMove(_ move: inout PlayerMove, machine: inout VirtualMachine)
        throws(VirtualMachineError.Fault)
    {
        let entity = move.entity
        let (forward, right, _) = CMath.angleVectors(machine.entities[entity, fields.angles])
        var forwardMove = move.command.forward
        if time < Double(machine.entities[entity, fields.teleportTime]) && forwardMove < 0 { forwardMove = 0 }
        var wish = forward * forwardMove + right * move.command.side
        let moveType = machine.entities.moveType(entity, fields)
        wish.z = moveType != .walk ? move.command.up : 0
        move.wishDirection = CMath.normalized(wish)
        move.wishSpeed = CMath.length(wish)
        let maximumSpeed = settings[.maximumSpeed]
        if move.wishSpeed > maximumSpeed {
            wish *= maximumSpeed / move.wishSpeed
            move.wishSpeed = maximumSpeed
        }
        if moveType == .noClip {
            machine.entities[entity, fields.velocity] = wish
        } else if move.isOnGround {
            try applyFriction(move, machine: &machine)
            accelerate(move, &machine.entities)
        } else {
            airAccelerate(move, wish: wish, &machine.entities)
        }
    }

    /// `SV_UserFriction`: ground friction, doubled near a drop-off so players stop at ledges.
    private func applyFriction(_ move: PlayerMove, machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        let entity = move.entity
        var velocity = machine.entities[entity, fields.velocity]
        let speed = CMath.squareRoot(velocity.x * velocity.x + velocity.y * velocity.y)
        guard speed != 0 else { return }
        // If the leading edge is over a dropoff, increase friction.
        let origin = machine.entities[entity, fields.origin]
        var start = SIMD3(origin.x + velocity.x / speed * 16, origin.y + velocity.y / speed * 16, 0)
        start.z = origin.z + machine.entities[entity, fields.minimum].z
        var stop = start
        stop.z = start.z - 34
        let trace = try world.move(
            from: start, minimum: .zero, maximum: .zero, to: stop, kind: .noMonsters, passing: entity,
            in: machine.entities)
        var friction = settings[.friction]
        if trace.fraction == 1 { friction *= settings[.edgeFriction] }
        let control = speed < settings[.stopSpeed] ? settings[.stopSpeed] : speed
        var newSpeed = max(Float(Double(speed) - frameTime * Double(control) * Double(friction)), 0)
        newSpeed /= speed
        velocity *= newSpeed
        machine.entities[entity, fields.velocity] = velocity
    }

    /// `SV_Accelerate`: speeds up toward the wished direction, never past the wished speed.
    private func accelerate(_ move: PlayerMove, _ entities: inout EntityStore) {
        var velocity = entities[move.entity, fields.velocity]
        let addSpeed = move.wishSpeed - CMath.dot(velocity, move.wishDirection)
        guard addSpeed > 0 else { return }
        let accelerate = min(
            Float(Double(settings[.acceleration]) * frameTime * Double(move.wishSpeed)), addSpeed)
        velocity += accelerate * move.wishDirection
        entities[move.entity, fields.velocity] = velocity
    }

    /// `SV_AirAccelerate`: in the air the wished speed counts only up to 30, which still lets
    /// players turn while jumping.
    private func airAccelerate(_ move: PlayerMove, wish: SIMD3<Float>, _ entities: inout EntityStore) {
        let direction = CMath.normalized(wish)
        let wishSpeed = min(CMath.length(wish), 30)
        var velocity = entities[move.entity, fields.velocity]
        let addSpeed = wishSpeed - CMath.dot(velocity, direction)
        guard addSpeed > 0 else { return }
        let accelerate = min(Float(Double(settings[.acceleration] * move.wishSpeed) * frameTime), addSpeed)
        velocity += accelerate * direction
        entities[move.entity, fields.velocity] = velocity
    }
}
