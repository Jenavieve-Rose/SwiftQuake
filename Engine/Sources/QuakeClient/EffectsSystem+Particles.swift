// SPDX-License-Identifier: GPL-2.0-or-later
// Emitters follow id Software's WinQuake r_part.c (R_RunParticleEffect, R_ParticleExplosion,
// R_ParticleExplosion2, R_BlobExplosion, R_LavaSplash, R_TeleportSplash, R_EntityParticles).
// Random draws happen in the C order, so the shared generator stays in step with WinQuake.
import Foundation
import QuakeFoundation

extension EffectsSystem {
    /// A puff of `count` particles drifting along `direction`; 1,024 asks for a rocket explosion.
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

    /// A rocket explosion: 1,024 particles flying out and cooling through the explosion ramps.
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

    /// The tarbaby's purple and blue blob burst.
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

    /// An explosion in a range of palette colours.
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

    /// A point within 16 units of `origin` and a velocity of up to 256 units a second on each axis.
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

    /// Lava bubbling up in a 32 × 32 grid, as when Chthon rises.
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

    /// The burst of white sparks where a teleporter delivers someone.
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

    /// The sphere of particles that orbits an entity with the bright-field effect.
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
