// SPDX-License-Identifier: GPL-2.0-or-later
// Entity effects and trails follow id Software's WinQuake cl_main.c (CL_RelinkEntities) and r_part.c
// (R_RocketTrail); temporary entities and beams follow cl_tent.c (CL_ParseTEnt, CL_ParseBeam, CL_UpdateTEnts).
import QuakeAssets
import QuakeFoundation
import simd

extension EffectsSystem {
    /// A sound a temporary entity makes; it is named by path because the server did not precache it.
    struct LocalSound: Sendable, Equatable {
        var path: String
        var origin: SIMD3<Float>
    }

    /// The trail a moving model leaves (`R_RocketTrail` types).
    enum Trail: Sendable, CaseIterable {
        case rocket, smoke, blood, wizardTracer, slightBlood, knightTracer, voreTrail

        /// The trail for a model's flags, in the order `CL_RelinkEntities` tests them.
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

    /// The lights and particles an entity gives off as it moves from `previousOrigin` to its pose.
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

    /// Up to three units off a trail point on each axis.
    private static func jitter(_ point: SIMD3<Float>, random: inout QuakeRandomGenerator) -> SIMD3<Float> {
        var result = point
        for axis in 0..<3 { result[axis] += Float(random.next() % 6 - 3) }
        return result
    }
}
