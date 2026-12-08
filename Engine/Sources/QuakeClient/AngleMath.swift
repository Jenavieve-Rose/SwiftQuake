// SPDX-License-Identifier: GPL-2.0-or-later
// Vector helpers from id Software's WinQuake mathlib.c (AngleVectors, anglemod) and cl_main.c.
import Foundation

/// Pitch, yaw and roll in degrees, and the view axes they describe.
public enum AngleMath {
    public struct Axes: Sendable, Equatable {
        public var forward: SIMD3<Float>
        public var right: SIMD3<Float>
        public var up: SIMD3<Float>
    }

    /// The forward, right and up vectors of a pitch, yaw, roll orientation (`AngleVectors`).
    public static func axes(of angles: SIMD3<Float>) -> Axes {
        let (sinPitch, cosPitch) = sineAndCosine(degrees: angles.x)
        let (sinYaw, cosYaw) = sineAndCosine(degrees: angles.y)
        let (sinRoll, cosRoll) = sineAndCosine(degrees: angles.z)
        return Axes(
            forward: SIMD3(cosPitch * cosYaw, cosPitch * sinYaw, -sinPitch),
            right: SIMD3(
                -sinRoll * sinPitch * cosYaw + cosRoll * sinYaw,
                -sinRoll * sinPitch * sinYaw - cosRoll * cosYaw,
                -sinRoll * cosPitch),
            up: SIMD3(
                cosRoll * sinPitch * cosYaw + sinRoll * sinYaw,
                cosRoll * sinPitch * sinYaw - sinRoll * cosYaw,
                cosRoll * cosPitch))
    }

    /// The sine and cosine of an angle in degrees, rounded as C rounds them: the angle is converted to
    /// single-precision radians, then the double-precision results are stored as floats.
    public static func sineAndCosine(degrees: Float) -> (Float, Float) {
        let radians = Float(Double(degrees) * (Double.pi * 2 / 360))
        return (Float(sin(Double(radians))), Float(cos(Double(radians))))
    }

    /// The forward vector of a pitch and yaw already in radians (`R_EntityParticles`).
    static func forward(pitch: Float, yaw: Float) -> SIMD3<Float> {
        let sinPitch = Float(sin(Double(pitch)))
        let cosPitch = Float(cos(Double(pitch)))
        return SIMD3(cosPitch * Float(cos(Double(yaw))), cosPitch * Float(sin(Double(yaw))), -sinPitch)
    }

    /// Interpolates each angle the short way round, as `CL_RelinkEntities` does.
    static func interpolate(from start: SIMD3<Float>, to end: SIMD3<Float>, fraction: Float) -> SIMD3<Float> {
        var delta = end - start
        for axis in 0..<3 {
            if delta[axis] > 180 {
                delta[axis] -= 360
            } else if delta[axis] < -180 {
                delta[axis] += 360
            }
        }
        return start + fraction * delta
    }

    /// An angle reduced to 0..<360 in steps of 360/65536 degrees (`anglemod`).
    static func reduced(_ degrees: Float) -> Float {
        // The C multiplies in double precision: `65536/360.0` is a double constant.
        let steps = Int(Double(degrees) * (65536 / 360.0)) & 0xffff
        return Float((360.0 / 65536) * Double(steps))
    }
}
