// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake sv_phys.c (SV_WalkMove, SV_Physics_Noclip, SV_Physics_Toss,
// SV_Physics_Step, SV_CheckWaterTransition).
import QuakeAssets
import QuakeFoundation
import QuakeVM

extension ServerRuntime {
    /// Moves a walking entity through its velocity for one frame, climbing steps, as `SV_WalkMove` does.
    ///
    /// The entity first flies along its velocity for the frame time. When a wall stops it and it was on the
    /// ground (or in water), the move is tried again from the old origin, 18 units higher (``stepHeight``),
    /// with the vertical velocity removed. The entity is then pressed back down (see `pressDown`), which is how
    /// players climb stairs. The step is skipped for entities that aren't `walk` movers, when the `noStep`
    /// setting is non-zero, and while the entity is in a water jump.
    ///
    /// Under the classic profile, if the raised move is blocked and ends where it started, the entity is
    /// considered stuck and an unstick move is tried (`SV_TryUnstick`). The extended profile skips this, as
    /// vkQuake does whenever its QuakeC extensions are on, which is always (ledger L14).
    ///
    /// ```swift
    /// try walkMove(entity, machine: &machine)
    /// ```
    ///
    /// - Parameters:
    ///   - entity: The entity to move.
    ///   - machine: The virtual machine whose entities and globals the move reads and writes.
    /// - Throws: `VirtualMachineError.Fault` when a QuakeC touch function that the move triggers faults.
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

    /// Presses an entity back down at the end of a stair climb.
    ///
    /// Landing on a floor keeps the climb, and a solid BSP entity then gets the `onGround` flag and its
    /// ground entity. Anything else restores the move made without the step.
    ///
    /// - Parameters:
    ///   - entity: The entity that has just stepped up.
    ///   - move: The push, in world units, with only a `z` component: down by the step height, plus
    ///     the old vertical velocity times the frame time.
    ///   - plainMove: The origin and velocity the entity had after the move that wasn't raised, restored when
    ///     the push doesn't land on a floor.
    ///   - machine: The virtual machine whose entities the push changes.
    /// - Throws: `VirtualMachineError.Fault` when a QuakeC touch function that the push triggers faults.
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

    /// Moves an entity that flies through everything, as `SV_Physics_Noclip` does.
    ///
    /// The entity thinks first. If it still exists, its angles and origin advance by their velocities
    /// times the frame time, and it is linked without touching triggers.
    ///
    /// ```swift
    /// try runNoClip(entity, machine: &machine)
    /// ```
    ///
    /// - Parameters:
    ///   - entity: The entity to move.
    ///   - machine: The virtual machine whose entities the move changes.
    /// - Throws: `VirtualMachineError.Fault` when the entity's think function faults.
    mutating func runNoClip(_ entity: EntityID, machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        guard try runThink(entity, machine: &machine) else { return }
        let scale = Float(frameTime)
        machine.entities[entity, fields.angles] = CMath.multiplyAdd(
            machine.entities[entity, fields.angles], scale, machine.entities[entity, fields.angularVelocity])
        machine.entities[entity, fields.origin] = CMath.multiplyAdd(
            machine.entities[entity, fields.origin], scale, machine.entities[entity, fields.velocity])
        try link(entity, touchingTriggers: false, machine: &machine)
    }

    /// Moves a thrown, bouncing or flying entity, as `SV_Physics_Toss` does.
    ///
    /// This runs grenades, gibs and other thrown things, and entities with the `fly`, `flyMissile` and
    /// `bounce` move types. Unless the entity is on the ground, it thinks, takes gravity (all but the
    /// flying types), and is pushed by its velocity. When it hits a surface its velocity is clipped
    /// along the surface (with an overbounce of 1.5 for `bounce`, otherwise 1), and it comes to rest on a
    /// floor that is flatter than ``floorNormal``. A bouncing entity only rests once its upward speed
    /// is under 60.
    ///
    /// ```swift
    /// try runToss(entity, machine: &machine)
    /// ```
    ///
    /// - Parameters:
    ///   - entity: The entity to move.
    ///   - machine: The virtual machine whose entities the move changes.
    /// - Throws: `VirtualMachineError.Fault` when a think or touch function faults.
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

    /// Moves a monster-style entity, as `SV_Physics_Step` does.
    ///
    /// An entity that isn't on the ground, flying or swimming falls under gravity until it lands, and
    /// plays a landing sound when it lands hard (its downward speed was more than a tenth of the
    /// gravity setting). After that it moves only by its own think functions.
    ///
    /// ```swift
    /// try runStep(entity, machine: &machine)
    /// ```
    ///
    /// - Parameters:
    ///   - entity: The entity to move.
    ///   - machine: The virtual machine whose entities the move changes.
    /// - Throws: `VirtualMachineError.Fault` when a think or touch function faults.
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

    /// Plays a splash when an entity enters or leaves water, as `SV_CheckWaterTransition` does.
    ///
    /// The first call for an entity only records the contents at its origin. After that the splash plays
    /// whenever the entity's in-water state changes. WinQuake stores the contents in `waterlevel` on the
    /// way out of the water, and that quirk stays.
    ///
    /// - Parameters:
    ///   - entity: The entity to check.
    ///   - machine: The virtual machine whose entities the check updates.
    /// - Throws: `VirtualMachineError.Fault` when the sound can't be started.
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
