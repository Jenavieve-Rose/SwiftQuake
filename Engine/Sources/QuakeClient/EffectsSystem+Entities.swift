// SPDX-License-Identifier: GPL-2.0-or-later
// Entity effects and trails follow id Software's WinQuake cl_main.c (CL_RelinkEntities) and r_part.c
// (R_RocketTrail); temporary entities and beams follow cl_tent.c (CL_ParseTEnt, CL_ParseBeam, CL_UpdateTEnts).
import QuakeAssets
import QuakeFoundation
import simd

extension EffectsSystem {
    /// A sound a temporary entity makes; it is named by path because the server did not precache it.
    ///
    /// ``EffectsSystem/spawn(_:time:random:)`` returns one for the effects that have a sound, and the client
    /// plays it at ``origin``.
    ///
    /// ```swift
    /// let sound = EffectsSystem.LocalSound(path: "weapons/r_exp3.wav", origin: origin)
    /// ```
    struct LocalSound: Sendable, Equatable {
        /// The sound's file name under the game's `sound` folder, such as `weapons/tink1.wav`.
        var path: String

        /// Where the sound plays, in world units.
        var origin: SIMD3<Float>
    }

    /// The trail a moving model leaves (`R_RocketTrail` types).
    ///
    /// A model's trail comes from its flags (see ``init(_:)``). ``EffectsSystem/emit(for:from:trail:time:random:)``
    /// leaves particles along the line the entity moved this frame, one every 3 units (6 for
    /// ``slightBlood``).
    ///
    /// ```swift
    /// let trail = EffectsSystem.Trail(model.trailEffects)  // `nil` for a model with no trail flag.
    /// ```
    enum Trail: Sendable, CaseIterable {
        /// Fire particles from a rocket, which also carries a light.
        case rocket

        /// Fire particles from a grenade, starting further along the fire ramp so they look greyer.
        case smoke

        /// Falling red particles.
        case blood

        /// Particles that drift sideways in alternating directions, in the wizard tracer's palette colours.
        case wizardTracer

        /// Falling red particles spaced twice as far apart as ``blood``, as a zombie leaves.
        case slightBlood

        /// Particles that drift sideways in alternating directions, in the knight tracer's palette colours.
        case knightTracer

        /// Short-lived particles scattered within 8 units of the path.
        case voreTrail

        /// Creates the trail for a model's flags, in the order `CL_RelinkEntities` tests them.
        ///
        /// The initializer returns `nil` when no trail flag is set. When several are, the first in the order
        /// blood, zombie, wizard, knight, rocket, grenade, vore wins.
        ///
        /// - Parameter effects: The model's effect flags.
        init?(_ effects: AliasModel.Effects) {
            if effects.contains(.bloodTrail) {
                self = .blood
            } else if effects.contains(.zombieTrail) {
                self = .slightBlood
            } else if effects.contains(.wizardTrail) {
                self = .wizardTracer
            } else if effects.contains(.knightTrail) {
                self = .knightTracer
            } else if effects.contains(.rocketTrail) {
                self = .rocket
            } else if effects.contains(.grenadeTrail) {
                self = .smoke
            } else if effects.contains(.vortTrail) {
                self = .voreTrail
            } else {
                return nil
            }
        }
    }

    /// Adds the lights and particles an entity gives off as it moves from `previousOrigin` to its pose.
    ///
    /// The effect flags in `pose.effects` give a bright-field sphere, a muzzle flash, a bright light or a dim
    /// light; each of the lights takes the entity's slot in ``lights``, so a new one replaces the last. A
    /// rocket trail also carries a small light. The flags are tested and the random numbers drawn in the order
    /// of `CL_RelinkEntities` (`cl_main.c`), so the shared generator stays in step with WinQuake.
    ///
    /// ```swift
    /// effects.emit(
    ///     for: entity.pose, from: previousOrigin, trail: EffectsSystem.Trail(trailEffects), time: state.time,
    ///     random: &random)
    /// ```
    ///
    /// - Parameters:
    ///   - pose: The entity's pose this frame; its `id` keys the lights it owns.
    ///   - previousOrigin: Where the entity was when it last gave off effects, in world units.
    ///   - trail: The trail to leave along the move, or `nil` for none.
    ///   - time: The client time, in seconds.
    ///   - random: The shared random generator.
    mutating func emit(
        for pose: EntityPose, from previousOrigin: SIMD3<Float>, trail: Trail?, time: Double,
        random: inout QuakeRandomGenerator
    ) {
        if pose.effects.contains(.brightField) { brightField(around: pose.origin, time: time, random: &random) }
        if pose.effects.contains(.muzzleFlash) {
            let forward = AngleMath.axes(of: pose.angles).forward
            let slot = allocateLight(key: pose.id, time: time)
            lights[slot].origin = pose.origin + SIMD3(0, 0, 16) + forward * 18
            lights[slot].radius = Float(200 + (random.next() & 31))
            lights[slot].minimumLight = 32
            lights[slot].dieTime = Float(time + 0.1)
        }
        if pose.effects.contains(.brightLight) {
            let slot = allocateLight(key: pose.id, time: time)
            lights[slot].origin = pose.origin + SIMD3(0, 0, 16)
            lights[slot].radius = Float(400 + (random.next() & 31))
            lights[slot].dieTime = Float(time + 0.001)
        }
        if pose.effects.contains(.dimLight) {
            let slot = allocateLight(key: pose.id, time: time)
            lights[slot].origin = pose.origin
            lights[slot].radius = Float(200 + (random.next() & 31))
            lights[slot].dieTime = Float(time + 0.001)
        }
        guard let trail else { return }
        leaveTrail(trail, from: previousOrigin, to: pose.origin, time: time, random: &random)
        if trail == .rocket {
            let slot = allocateLight(key: pose.id, time: time)
            lights[slot].origin = pose.origin
            lights[slot].radius = 200
            lights[slot].dieTime = Float(time + 0.01)
        }
    }

    /// Adds the particles of `trail` along the line from `start` to `end`, one every 3 units (6 for a
    /// ``Trail/slightBlood`` trail).
    ///
    /// The loop stops early when the particle pool fills, as `R_RocketTrail` does.
    ///
    /// - Parameters:
    ///   - trail: The kind of trail.
    ///   - start: The entity's previous position, in world units.
    ///   - end: The entity's new position, in world units.
    ///   - time: The client time, in seconds.
    ///   - random: The shared random generator.
    private mutating func leaveTrail(
        _ trail: Trail, from start: SIMD3<Float>, to end: SIMD3<Float>, time: Double,
        random: inout QuakeRandomGenerator
    ) {
        var position = start
        var remaining = distance(start, end)
        let direction = remaining > 0 ? (end - start) / remaining : .zero
        while remaining > 0 {
            remaining -= trail == .slightBlood ? 6 : 3
            guard hasParticleRoom else { return }
            switch trail {
            case .rocket, .smoke:
                let ramp = Float((random.next() & 3) + (trail == .smoke ? 2 : 0))
                addParticle(
                    Self.jitter(position, random: &random), color: Self.fireRamp[Int(ramp)], dieTime: time + 2,
                    behaviour: .fire, ramp: ramp)
            case .blood, .slightBlood:
                let color = 67 + (random.next() & 3)
                addParticle(
                    Self.jitter(position, random: &random), color: color, dieTime: time + 2, behaviour: .gravity)
            case .wizardTracer, .knightTracer:
                let color = (trail == .wizardTracer ? 52 : 230) + ((tracerCount & 4) << 1)
                tracerCount += 1
                let side: Float = tracerCount & 1 == 1 ? 30 : -30
                let velocity = SIMD3(direction.y * side, -direction.x * side, 0)
                addParticle(position, velocity: velocity, color: color, dieTime: time + 0.5, behaviour: .fixed)
            case .voreTrail:
                let color = 9 * 16 + 8 + (random.next() & 3)
                var scattered = position
                for axis in 0..<3 { scattered[axis] += Float((random.next() & 15) - 8) }
                addParticle(scattered, color: color, dieTime: time + 0.3, behaviour: .fixed)
            }
            position += direction
        }
    }

    /// Returns a point up to three units off `point` on each axis.
    ///
    /// - Parameters:
    ///   - point: The trail point, in world units.
    ///   - random: The shared random generator.
    /// - Returns: The moved point.
    private static func jitter(_ point: SIMD3<Float>, random: inout QuakeRandomGenerator) -> SIMD3<Float> {
        var result = point
        for axis in 0..<3 { result[axis] += Float(random.next() % 6 - 3) }
        return result
    }
}
