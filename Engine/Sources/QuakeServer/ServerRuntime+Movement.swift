// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake sv_phys.c (SV_WalkMove, SV_Physics_Noclip, SV_Physics_Toss,
// SV_Physics_Step, SV_CheckWaterTransition).
import QuakeAssets
import QuakeFoundation
import QuakeVM

extension ServerRuntime {
    /// `SV_WalkMove`: a player's move. When a wall stops it, the move is tried again 18 units
    /// higher and then pressed back down, which climbs stairs.
    mutating func walkMove(_ entity: EntityID, machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        var flags = machine.entities.flags(entity, fields)
        let wasOnGround = flags.contains(.onGround)
        flags.remove(.onGround)
        machine.entities.setFlags(flags, of: entity, fields)
        let oldOrigin = machine.entities[entity, fields.origin]
        let oldVelocity = machine.entities[entity, fields.velocity]
        var result = try flyMove(entity, time: Float(frameTime), machine: &machine)
        // WinQuake shares one `steptrace` between both fly moves; the unstick moves keep their own.
        var wallTrace = result.wallTrace
        guard result.blocked.contains(.wall) else { return }  // Not blocked by a wall or step.
        // Don't stair up in midair.
        guard wasOnGround || machine.entities[entity, fields.waterLevel] != 0 else { return }
        guard machine.entities.moveType(entity, fields) == .walk, settings[.noStep] == 0 else { return }
        // WinQuake asks `sv_player`, which is this entity whenever a client moves.
        guard !machine.entities.flags(entity, fields).contains(.waterJump) else { return }
        let noStepOrigin = machine.entities[entity, fields.origin]
        let noStepVelocity = machine.entities[entity, fields.velocity]
        // Try moving up and forward to go up a step.
        machine.entities[entity, fields.origin] = oldOrigin
        let downMove = SIMD3<Float>(0, 0, Float(Double(-Self.stepHeight) + Double(oldVelocity.z) * frameTime))
        _ = try pushEntity(entity, by: SIMD3(0, 0, Self.stepHeight), machine: &machine)
        machine.entities[entity, fields.velocity] = SIMD3(oldVelocity.x, oldVelocity.y, 0)
        result = try flyMove(entity, time: Float(frameTime), machine: &machine)
        if let trace = result.wallTrace { wallTrace = trace }
        // Check for stuckness, possibly due to the limited precision of floats in the clipping hulls.
        // vkQuake skips this whenever QuakeC extensions are on, which is always (ledger L14).
        if !result.blocked.isEmpty && !levelBuiltins.profile.follows(.extensionSkipsUnstick) {
            let origin = machine.entities[entity, fields.origin]
            if abs(oldOrigin.y - origin.y) < 0.03125 && abs(oldOrigin.x - origin.x) < 0.03125 {
                result = try tryUnstick(entity, oldVelocity: oldVelocity, machine: &machine)
            }
        }
        // Extra friction based on view angle.
        if result.blocked.contains(.wall), let wall = wallTrace {
            wallFriction(entity, trace: wall, entities: &machine.entities)
        }
        try pressDown(entity, by: downMove, orRestore: (noStepOrigin, noStepVelocity), machine: &machine)
    }

    /// The end of a stair climb: press back down. Landing on a floor keeps the climb; anything
    /// else restores the plain move.
    private mutating func pressDown(
        _ entity: EntityID, by move: SIMD3<Float>, orRestore plainMove: (origin: SIMD3<Float>, velocity: SIMD3<Float>),
        machine: inout VirtualMachine
    ) throws(VirtualMachineError.Fault) {
        let downTrace = try pushEntity(entity, by: move, machine: &machine)
        guard Double(downTrace.planeNormal.z) > Self.floorNormal else {
            // The step up hit nothing to stand on, so use the original move.
            machine.entities[entity, fields.origin] = plainMove.origin
            machine.entities[entity, fields.velocity] = plainMove.velocity
            return
        }
        if machine.entities.solid(entity, fields) == .bsp {
            var landed = machine.entities.flags(entity, fields)
            landed.insert(.onGround)
            machine.entities.setFlags(landed, of: entity, fields)
            machine.entities[entity, fields.groundEntity] = downTrace.entity ?? .world
        }
    }

    /// `SV_Physics_Noclip`: flies through everything.
    mutating func runNoClip(_ entity: EntityID, machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        guard try runThink(entity, machine: &machine) else { return }
        let scale = Float(frameTime)
        machine.entities[entity, fields.angles] = CMath.multiplyAdd(
            machine.entities[entity, fields.angles], scale, machine.entities[entity, fields.angularVelocity])
        machine.entities[entity, fields.origin] = CMath.multiplyAdd(
            machine.entities[entity, fields.origin], scale, machine.entities[entity, fields.velocity])
        try link(entity, touchingTriggers: false, machine: &machine)
    }

    /// `SV_Physics_Toss`: grenades, gibs and other thrown things, including fly and bounce.
    mutating func runToss(_ entity: EntityID, machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        guard try runThink(entity, machine: &machine) else { return }
        guard !machine.entities.flags(entity, fields).contains(.onGround) else { return }  // At rest.
        checkVelocity(entity, machine: &machine)
        let moveType = machine.entities.moveType(entity, fields)
        if moveType != .fly && moveType != .flyMissile { addGravity(entity, machine: &machine) }
        let scale = Float(frameTime)
        machine.entities[entity, fields.angles] = CMath.multiplyAdd(
            machine.entities[entity, fields.angles], scale, machine.entities[entity, fields.angularVelocity])
        let trace = try pushEntity(entity, by: machine.entities[entity, fields.velocity] * scale, machine: &machine)
        guard trace.fraction != 1, !machine.entities.isFree(entity) else { return }
        let backoff: Float = moveType == .bounce ? 1.5 : 1
        let velocity = Self.clipVelocity(
            machine.entities[entity, fields.velocity], normal: trace.planeNormal, overbounce: backoff)
        machine.entities[entity, fields.velocity] = velocity
        // Stop if on the ground.
        if Double(trace.planeNormal.z) > Self.floorNormal && (velocity.z < 60 || moveType != .bounce) {
            var flags = machine.entities.flags(entity, fields)
            flags.insert(.onGround)
            machine.entities.setFlags(flags, of: entity, fields)
            machine.entities[entity, fields.groundEntity] = trace.entity ?? .world
            machine.entities[entity, fields.velocity] = .zero
            machine.entities[entity, fields.angularVelocity] = .zero
        }
        try checkWaterTransition(entity, machine: &machine)
    }

    /// `SV_Physics_Step`: monsters fall under gravity until they land, then move only by their
    /// own thinks.
    mutating func runStep(_ entity: EntityID, machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        // Freefall when not on the ground and not flying or swimming.
        if machine.entities.flags(entity, fields).isDisjoint(with: [.onGround, .fly, .swim]) {
            let landsHard =
                Double(machine.entities[entity, fields.velocity].z) < Double(settings[.gravity]) * -0.1
            addGravity(entity, machine: &machine)
            checkVelocity(entity, machine: &machine)
            try flyMove(entity, time: Float(frameTime), machine: &machine)
            try link(entity, touchingTriggers: true, machine: &machine)
            if machine.entities.flags(entity, fields).contains(.onGround) && landsHard {
                try startSound(
                    on: entity, channel: 0, sample: "demon/dland2.wav", volume: 255, attenuation: 1,
                    in: machine.entities)
            }
        }
        _ = try runThink(entity, machine: &machine)
        try checkWaterTransition(entity, machine: &machine)
    }

    /// `SV_CheckWaterTransition`: splashes when entering or leaving water. WinQuake stores the
    /// contents in `waterlevel` on the way out, and that quirk stays.
    private mutating func checkWaterTransition(_ entity: EntityID, machine: inout VirtualMachine)
        throws(VirtualMachineError.Fault)
    {
        let contents = world.pointContents(at: machine.entities[entity, fields.origin])
        let contentsValue = Float(contents.rawValue)
        let empty = Float(BSPContents.empty.rawValue)
        if machine.entities[entity, fields.waterType] == 0 {  // Just spawned here.
            machine.entities[entity, fields.waterType] = contentsValue
            machine.entities[entity, fields.waterLevel] = 1
            return
        }
        let isInWater = contents.rawValue <= BSPContents.water.rawValue
        let wasInWater = machine.entities[entity, fields.waterType] != empty
        if isInWater != wasInWater {
            try startSound(
                on: entity, channel: 0, sample: "misc/h2ohit1.wav", volume: 255, attenuation: 1, in: machine.entities)
        }
        machine.entities[entity, fields.waterType] = isInWater ? contentsValue : empty
        machine.entities[entity, fields.waterLevel] = isInWater ? 1 : contentsValue
    }
}
