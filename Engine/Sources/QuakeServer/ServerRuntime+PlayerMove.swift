// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake sv_user.c (SV_ClientThink, SV_AirMove, SV_UserFriction,
// SV_Accelerate, SV_AirAccelerate, DropPunchAngle, SV_WaterMove, SV_WaterJump) and view.c
// (V_CalcRoll). `host_frametime` is a double, so the speed updates that use it round once.
import QuakeFoundation
import QuakeVM

/// The player being moved and the command moving it, shared by the steps of `SV_ClientThink`.
///
/// WinQuake shares these values between the steps through file globals. `think(client:machine:)` makes
/// one value for each client each frame, and the air-move, friction and acceleration steps read it.
/// `airMove` fills in the wished direction and speed before the later steps use them.
///
/// ```swift
/// var move = PlayerMove(
///     entity: entity, command: clients[index].command,
///     isOnGround: machine.entities.flags(entity, fields).contains(.onGround))
/// ```
private struct PlayerMove {
    /// The player's entity.
    let entity: EntityID

    /// The client's latest movement command: how hard it pushes forward, sideways and up.
    let command: MoveCommand

    /// A Boolean value that indicates whether the player was on the ground when this frame's move began.
    let isOnGround: Bool

    /// The unit direction the player wishes to move in (`wishdir`), or zero if it wishes no movement.
    var wishDirection = SIMD3<Float>.zero

    /// The speed the player wishes to move at (`wishspeed`), capped at the maximum-speed setting.
    var wishSpeed: Float = 0
}

extension ServerRuntime {
    /// Moves a client's player for one frame by its latest command, as `SV_ClientThink` does.
    ///
    /// The player's view kick decays, and a dead player (health of 0 or less) goes no further. Otherwise
    /// the view angles become body angles (pitch minus a third of the view's, the view's yaw, and a roll that
    /// leans into the side speed), unless QuakeC has set `fixangle`. The player then moves by its
    /// command: a water jump, swimming (water level 2 or more, unless the player has no-clip) or an air
    /// move. Players whose move type is `none` aren't moved.
    ///
    /// ```swift
    /// if !runtime.isPaused && runsWorld { try runtime.think(client: index, machine: &machine) }
    /// ```
    ///
    /// - Parameters:
    ///   - index: The client's slot in `clients`; the player is entity `index + 1`.
    ///   - machine: The virtual machine whose entities the move changes.
    /// - Throws: `VirtualMachineError.Fault` when the ground-friction trace faults.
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

    /// Returns the sideways lean of a moving player, as `V_CalcRoll` does.
    ///
    /// The lean grows linearly with the speed to the player's right until it reaches the roll-speed
    /// setting, and stays at the roll-angle setting beyond that. Leaning left gives a negative value.
    ///
    /// - Parameters:
    ///   - angles: The player's body angles.
    ///   - velocity: The player's velocity, in units per second.
    /// - Returns: The roll angle, in degrees.
    private func roll(for angles: SIMD3<Float>, velocity: SIMD3<Float>) -> Float {
        var side = CMath.dot(velocity, CMath.angleVectors(angles).right)
        let sign: Float = side < 0 ? -1 : 1
        side = abs(side)
        let value = settings[.rollAngle]
        side = side < settings[.rollSpeed] ? side * value / settings[.rollSpeed] : value
        return side * sign
    }

    /// Decays the player's view kick by 10 degrees a second, as `DropPunchAngle` does.
    ///
    /// - Parameters:
    ///   - entity: The player's entity.
    ///   - entities: The entities whose punch angle is shortened, never below zero length.
    private func dropPunchAngle(_ entity: EntityID, _ entities: inout EntityStore) {
        let punch = entities[entity, fields.punchAngle]
        let direction = CMath.normalized(punch)
        let length = max(Float(Double(CMath.length(punch)) - 10 * frameTime), 0)
        entities[entity, fields.punchAngle] = direction * length
    }

    /// Keeps a water jump's push until it times out or the player leaves the water, as `SV_WaterJump` does.
    ///
    /// The jump ends when the server time passes the entity's `teleportTime` or its water level is 0. The
    /// horizontal velocity is set from the entity's move direction on every call.
    ///
    /// - Parameters:
    ///   - entity: The player's entity.
    ///   - entities: The entities whose flags and velocity change.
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

    /// Moves a swimming player, with water friction and sinking when idle, as `SV_WaterMove` does.
    ///
    /// The wished velocity follows the view angles and the command, including its upward push. A player
    /// that gives no command drifts down at 60 units a second. The wished speed is capped at the
    /// maximum-speed setting and then scaled by 0.7. Friction slows the current velocity, then the
    /// velocity accelerates towards the wish.
    ///
    /// - Parameters:
    ///   - move: The player and its command.
    ///   - entities: The entities whose velocity changes.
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

    /// Moves a walking or flying player by its command, as `SV_AirMove` does.
    ///
    /// The wished direction and speed come from the body angles and the command. A walking player has no
    /// vertical wish. A no-clip player's velocity becomes the wish outright; a player on the ground gets
    /// friction and then acceleration; a player in the air gets the limited air acceleration. Moving
    /// backwards is cancelled while the player's `teleportTime` hasn't passed.
    ///
    /// - Parameters:
    ///   - move: The player and its command. Its wished direction and speed are set here.
    ///   - machine: The virtual machine whose entities hold the velocity, and which the friction trace uses.
    /// - Throws: `VirtualMachineError.Fault` when the friction trace faults.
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

    /// Slows a player on the ground, as `SV_UserFriction` does.
    ///
    /// The friction setting is multiplied by the edge-friction setting when the point 16 units ahead has no
    /// floor within 34 units below the player's feet, so that players stop at ledges. A speed below the
    /// stop-speed setting is treated as the stop speed, so slow players stop quickly.
    ///
    /// - Parameters:
    ///   - move: The player and its command.
    ///   - machine: The virtual machine whose entities hold the velocity, and which the floor trace uses.
    /// - Throws: `VirtualMachineError.Fault` when the floor trace faults.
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

    /// Speeds the player up towards its wished direction, never past the wished speed, as `SV_Accelerate` does.
    ///
    /// - Parameters:
    ///   - move: The player, with its wished direction and speed.
    ///   - entities: The entities whose velocity changes.
    private func accelerate(_ move: PlayerMove, _ entities: inout EntityStore) {
        var velocity = entities[move.entity, fields.velocity]
        let addSpeed = move.wishSpeed - CMath.dot(velocity, move.wishDirection)
        guard addSpeed > 0 else { return }
        let accelerate = min(
            Float(Double(settings[.acceleration]) * frameTime * Double(move.wishSpeed)), addSpeed)
        velocity += accelerate * move.wishDirection
        entities[move.entity, fields.velocity] = velocity
    }

    /// Speeds the player up in the air, as `SV_AirAccelerate` does.
    ///
    /// The wished speed counts only up to 30 when working out how much speed to add, which still lets
    /// players turn while jumping.
    ///
    /// - Parameters:
    ///   - move: The player, with its wished speed.
    ///   - wish: The wished velocity: the wished direction times the wished speed.
    ///   - entities: The entities whose velocity changes.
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
