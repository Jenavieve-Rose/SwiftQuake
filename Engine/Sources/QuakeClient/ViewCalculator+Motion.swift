// SPDX-License-Identifier: GPL-2.0-or-later
// Precision follows the C: float storage with double intermediates where WinQuake's view.c and
// mathlib.c mix them.
import Foundation

extension ViewCalculator {
    /// Returns the walking bob (`V_CalcBob`): up and down with the player's horizontal speed, once per
    /// `bobCycle`.
    ///
    /// The bob is limited to between -7 and 4 units, and rises over the first `bobUp` of each cycle.
    ///
    /// ```swift
    /// let offset = ViewCalculator.bob(time: clientTime, velocity: player.velocity)
    /// ```
    ///
    /// - Parameters:
    ///   - time: The client time, in seconds.
    ///   - velocity: The player's velocity; only the horizontal part is used.
    /// - Returns: The height to add to the eye, in world units.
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

    /// Returns the lean into sideways motion (`V_CalcRoll`).
    ///
    /// The roll grows with the sideways speed up to `rollSpeed`, then stays at `rollAngle`.
    ///
    /// - Parameters:
    ///   - angles: The view angles the player's right axis comes from.
    ///   - velocity: The player's velocity.
    /// - Returns: The roll to add to the view, in degrees: positive when moving to the right.
    static func roll(angles: SIMD3<Float>, velocity: SIMD3<Float>) -> Float {
        let right = AngleMath.axes(of: angles).right
        let side = velocity.x * right.x + velocity.y * right.y + velocity.z * right.z
        let magnitude = abs(side) < rollSpeed ? abs(side) * rollAngle / rollSpeed : rollAngle
        return side < 0 ? -magnitude : magnitude
    }

    /// Returns the eye position held within the player's box (`V_BoundOffsets`).
    ///
    /// The eye stays within 14 units either side of `origin` horizontally, 22 units below it and 30 above.
    ///
    /// - Parameters:
    ///   - eye: The wanted eye position.
    ///   - origin: The player's origin.
    /// - Returns: `eye` with each coordinate limited to that range.
    static func bounded(_ eye: SIMD3<Float>, around origin: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(
            min(max(eye.x, origin.x - 14), origin.x + 14),
            min(max(eye.y, origin.y - 14), origin.y + 14),
            min(max(eye.z, origin.z - 22), origin.z + 30))
    }

    /// Returns a unit vector in the direction of `vector`, or `vector` itself when it is zero
    /// (`VectorNormalize`).
    ///
    /// - Parameter vector: The vector to scale.
    /// - Returns: The vector with a length of 1.
    static func normalized(_ vector: SIMD3<Float>) -> SIMD3<Float> {
        let length = Float(sqrt(Double(vector.x * vector.x + vector.y * vector.y + vector.z * vector.z)))
        guard length != 0 else { return vector }
        return vector * (1 / length)
    }
}

extension ViewCalculator {
    /// Returns a vector's length, computed as `VectorNormalize` does.
    ///
    /// - Parameter vector: The vector to measure.
    /// - Returns: The length.
    static func length(_ vector: SIMD3<Float>) -> Float {
        Float(sqrt(Double(vector.x * vector.x + vector.y * vector.y + vector.z * vector.z)))
    }
}
