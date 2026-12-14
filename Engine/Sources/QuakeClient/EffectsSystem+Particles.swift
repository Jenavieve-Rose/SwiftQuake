// SPDX-License-Identifier: GPL-2.0-or-later
// Emitters follow id Software's WinQuake r_part.c (R_RunParticleEffect, R_ParticleExplosion,
// R_ParticleExplosion2, R_BlobExplosion, R_LavaSplash, R_TeleportSplash, R_EntityParticles).
// Random draws happen in the C order, so the shared generator stays in step with WinQuake.
import Foundation
import QuakeFoundation

extension EffectsSystem {
    /// Adds a puff of `count` particles drifting along `direction`; 1,024 asks for a rocket explosion.
    ///
    /// This is the `svc_particle` effect (`R_RunParticleEffect`). The particles fall under gravity and last
    /// up to 0.4 seconds. Each takes a random shade from the block of eight palette colours that holds `color`.
    ///
    /// ```swift
    /// effects.runParticleEffect(
    ///     at: origin, direction: .zero, count: 20, color: 0, time: state.time, random: &random)
    /// ```
    ///
    /// - Parameters:
    ///   - origin: The centre of the puff, in world units; each particle lands within 8 units of it.
    ///   - direction: The server's direction vector; each particle's velocity is 15 times it.
    ///   - count: The number of particles. 1,024 makes a rocket explosion instead, as ``explode(at:time:random:)``.
    ///   - color: A palette index; the low three bits are replaced by a random value.
    ///   - time: The client time, in seconds.
    ///   - random: The shared random generator, drawn from in WinQuake's order.
    mutating func runParticleEffect(
        at origin: SIMD3<Float>, direction: SIMD3<Float>, count: Int, color: Int, time: Double,
        random: inout QuakeRandomGenerator
    ) {
        if count == 1024 {
            explode(at: origin, time: time, random: &random)
            return
        }
        for _ in 0..<count {
            guard hasParticleRoom else { return }
            let dieTime = time + 0.1 * Double(random.next() % 5)
            let shade = (color & ~7) + (random.next() & 7)
            var position = origin
            for axis in 0..<3 { position[axis] += Float((random.next() & 15) - 8) }
            addParticle(position, velocity: direction * 15, color: shade, dieTime: dieTime, behaviour: .gravity)
        }
    }

    /// Adds a rocket explosion: 1,024 particles flying out and cooling through the explosion ramps.
    ///
    /// Alternate particles use ``EffectsSystem/Behaviour/explode`` and
    /// ``EffectsSystem/Behaviour/fadingExplode``. They live for five seconds unless they reach the end of
    /// their ramp first (`R_ParticleExplosion`).
    ///
    /// - Parameters:
    ///   - origin: The centre of the explosion, in world units.
    ///   - time: The client time, in seconds.
    ///   - random: The shared random generator, drawn from in WinQuake's order.
    mutating func explode(at origin: SIMD3<Float>, time: Double, random: inout QuakeRandomGenerator) {
        for index in 0..<1024 {
            guard hasParticleRoom else { return }
            let ramp = Float(random.next() & 3)
            let (position, velocity) = Self.scatter(origin, random: &random)
            addParticle(
                position, velocity: velocity, color: Self.explosionRamp[0], dieTime: time + 5,
                behaviour: index & 1 == 1 ? .explode : .fadingExplode, ramp: ramp)
        }
    }

    /// Adds the tarbaby's purple and blue blob burst: 1,024 particles in two colour groups.
    ///
    /// Odd-numbered particles are purple and use ``EffectsSystem/Behaviour/blob``; the others are blue and
    /// use ``EffectsSystem/Behaviour/spreadingBlob`` (`R_BlobExplosion`).
    ///
    /// - Parameters:
    ///   - origin: The centre of the burst, in world units.
    ///   - time: The client time, in seconds.
    ///   - random: The shared random generator, drawn from in WinQuake's order.
    mutating func blobExplosion(at origin: SIMD3<Float>, time: Double, random: inout QuakeRandomGenerator) {
        for index in 0..<1024 {
            guard hasParticleRoom else { return }
            let dieTime = time + 1 + Double(random.next() & 8) * 0.05
            let isOdd = index & 1 == 1
            let color = (isOdd ? 66 : 150) + random.next() % 6
            let (position, velocity) = Self.scatter(origin, random: &random)
            addParticle(
                position, velocity: velocity, color: color, dieTime: dieTime, behaviour: isOdd ? .blob : .spreadingBlob)
        }
    }

    /// Adds an explosion of 512 particles in a range of palette colours.
    ///
    /// The particles take the range's colours in turn and last 0.3 seconds (`R_ParticleExplosion2`).
    ///
    /// - Parameters:
    ///   - origin: The centre of the explosion, in world units.
    ///   - colorStart: The first palette index of the range.
    ///   - colorLength: The number of palette indices in the range; must be greater than 0.
    ///   - time: The client time, in seconds.
    ///   - random: The shared random generator, drawn from in WinQuake's order.
    mutating func colouredExplosion(
        at origin: SIMD3<Float>, colorStart: Int, colorLength: Int, time: Double, random: inout QuakeRandomGenerator
    ) {
        for index in 0..<512 {
            guard hasParticleRoom else { return }
            let (position, velocity) = Self.scatter(origin, random: &random)
            addParticle(
                position, velocity: velocity, color: colorStart + index % colorLength, dieTime: time + 0.3,
                behaviour: .blob)
        }
    }

    /// Returns a point within 16 units of `origin` and a velocity of up to 256 units a second on each axis.
    ///
    /// - Parameters:
    ///   - origin: The centre to scatter around, in world units.
    ///   - random: The shared random generator, drawn from in WinQuake's order.
    /// - Returns: The position, then the velocity.
    private static func scatter(
        _ origin: SIMD3<Float>, random: inout QuakeRandomGenerator
    ) -> (SIMD3<Float>, SIMD3<Float>) {
        var position = origin
        var velocity = SIMD3<Float>.zero
        for axis in 0..<3 {
            position[axis] += Float(random.next() % 32 - 16)
            velocity[axis] = Float(random.next() % 512 - 256)
        }
        return (position, velocity)
    }

    /// Adds lava bubbling up in a 32 × 32 grid, as when Chthon rises.
    ///
    /// One falling particle for each grid cell spreads out from the grid, so the effect adds 1,024 particles
    /// unless the pool fills (`R_LavaSplash`).
    ///
    /// - Parameters:
    ///   - origin: The centre of the grid, in world units.
    ///   - time: The client time, in seconds.
    ///   - random: The shared random generator, drawn from in WinQuake's order.
    mutating func lavaSplash(at origin: SIMD3<Float>, time: Double, random: inout QuakeRandomGenerator) {
        for row in -16..<16 {
            for column in -16..<16 {
                guard hasParticleRoom else { return }
                let dieTime = time + 2 + Double(random.next() & 31) * 0.02
                let color = 224 + (random.next() & 7)
                var direction = SIMD3(
                    Float(column * 8 + (random.next() & 7)), Float(row * 8 + (random.next() & 7)), 256)
                let position = origin + SIMD3(direction.x, direction.y, Float(random.next() & 63))
                direction = ViewCalculator.normalized(direction)
                let speed = Float(50 + (random.next() & 63))
                addParticle(position, velocity: direction * speed, color: color, dieTime: dieTime, behaviour: .gravity)
            }
        }
    }

    /// Adds the burst of white sparks where a teleporter delivers someone.
    ///
    /// The particles start on a grid around `origin` and fly outwards under gravity (`R_TeleportSplash`).
    ///
    /// - Parameters:
    ///   - origin: The centre of the burst, in world units.
    ///   - time: The client time, in seconds.
    ///   - random: The shared random generator, drawn from in WinQuake's order.
    mutating func teleportSplash(at origin: SIMD3<Float>, time: Double, random: inout QuakeRandomGenerator) {
        for row in stride(from: -16, to: 16, by: 4) {
            for column in stride(from: -16, to: 16, by: 4) {
                for layer in stride(from: -24, to: 32, by: 4) {
                    guard hasParticleRoom else { return }
                    let dieTime = time + 0.2 + Double(random.next() & 7) * 0.02
                    let color = 7 + (random.next() & 7)
                    let direction = SIMD3(Float(column * 8), Float(row * 8), Float(layer * 8))
                    var position = origin
                    position.x += Float(row + (random.next() & 3))
                    position.y += Float(column + (random.next() & 3))
                    position.z += Float(layer + (random.next() & 3))
                    let speed = Float(50 + (random.next() & 63))
                    addParticle(
                        position, velocity: ViewCalculator.normalized(direction) * speed, color: color,
                        dieTime: dieTime, behaviour: .gravity)
                }
            }
        }
    }

    /// Adds the sphere of particles that orbits an entity with the bright-field effect.
    ///
    /// One particle is added for each vertex normal of the alias-model table (`R_EntityParticles`). Each
    /// lives for 0.01 seconds, so the entity adds the sphere again every frame. The particles' spin rates
    /// are drawn from the generator the first time this runs and kept in ``brightFieldRates``.
    ///
    /// - Parameters:
    ///   - origin: The entity's position, in world units.
    ///   - time: The client time, in seconds, which also sets how far each particle has turned.
    ///   - random: The shared random generator, drawn from in WinQuake's order.
    mutating func brightField(around origin: SIMD3<Float>, time: Double, random: inout QuakeRandomGenerator) {
        // WinQuake fills the rates when the first one is zero, so a zero first draw refills them.
        if brightFieldRates.first.map({ $0.x == 0 }) ?? true {
            brightFieldRates = VertexNormals.table.map { _ in
                SIMD3(Float(random.next() & 255), Float(random.next() & 255), Float(random.next() & 255)) * 0.01
            }
        }
        for (index, normal) in VertexNormals.table.enumerated() {
            guard hasParticleRoom else { return }
            let yaw = Float(time * Double(brightFieldRates[index].x))
            let pitch = Float(time * Double(brightFieldRates[index].y))
            let forward = AngleMath.forward(pitch: pitch, yaw: yaw)
            addParticle(
                origin + normal * 64 + forward * 16, color: Self.explosionRamp[0], dieTime: time + 0.01,
                behaviour: .explode)
        }
    }
}
