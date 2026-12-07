// SPDX-License-Identifier: GPL-2.0-or-later
// Precision follows the C: float storage with double intermediates where WinQuake's view.c and
// mathlib.c mix them.
import Foundation

extension ViewCalculator {
    /// The walking bob (`V_CalcBob`): up and down with the player's horizontal speed, once per `bobCycle`.
    static func bob(time: Double, velocity: SIMD3<Float>) -> Float {
        let wholeCycles = Float(Int(time / Double(bobCycle))) * bobCycle
        var cycle = Float(time - Double(wholeCycles)) / bobCycle
        if cycle < bobUp {
            cycle = Float(Double.pi * Double(cycle) / Double(bobUp))
        } else {
            cycle = Float(Double.pi + Double.pi * Double(cycle - bobUp) / (1.0 - Double(bobUp)))
        }
        let horizontalSpeedSquared = velocity.x * velocity.x + velocity.y * velocity.y
        var bob = Float(sqrt(Double(horizontalSpeedSquared)) * Double(bobScale))
        bob = Float(Double(bob) * 0.3 + Double(bob) * 0.7 * sin(Double(cycle)))
        return min(4, max(-7, bob))
    }

    /// The lean into sideways motion (`V_CalcRoll`).
    static func roll(angles: SIMD3<Float>, velocity: SIMD3<Float>) -> Float {
        let right = AngleMath.axes(of: angles).right
        let side = velocity.x * right.x + velocity.y * right.y + velocity.z * right.z
        let magnitude = abs(side) < rollSpeed ? abs(side) * rollAngle / rollSpeed : rollAngle
        return side < 0 ? -magnitude : magnitude
    }

    /// Keeps the eye within the player's box (`V_BoundOffsets`).
    static func bounded(_ eye: SIMD3<Float>, around origin: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(
            min(max(eye.x, origin.x - 14), origin.x + 14),
            min(max(eye.y, origin.y - 14), origin.y + 14),
            min(max(eye.z, origin.z - 22), origin.z + 30))
    }

    /// A unit vector, or zero for a zero vector (`VectorNormalize`).
    static func normalized(_ vector: SIMD3<Float>) -> SIMD3<Float> {
        let length = Float(sqrt(Double(vector.x * vector.x + vector.y * vector.y + vector.z * vector.z)))
        guard length != 0 else { return vector }
        return vector * (1 / length)
    }
}

extension ViewCalculator {
    /// A vector's length, computed as `VectorNormalize` does.
    static func length(_ vector: SIMD3<Float>) -> Float {
        Float(sqrt(Double(vector.x * vector.x + vector.y * vector.y + vector.z * vector.z)))
    }
}
