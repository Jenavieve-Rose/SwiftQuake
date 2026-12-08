// SPDX-License-Identifier: GPL-2.0-or-later
// Conversions that behave as the C reference does on arm64, built with -fwrapv: id Software's WinQuake
// casts floats to int freely and relies on wrapping integer arithmetic.
import Foundation

extension Int32 {
    /// C's `(int)value` on arm64 (`fcvtzs`): truncates toward zero, clamps out-of-range values and maps NaN to 0.
    @inline(__always)
    public init(saturating value: Float) {
        if value.isNaN {
            self = 0
        } else if value >= 2_147_483_648 {
            self = .max
        } else if value < -2_147_483_648 {
            self = .min
        } else {
            self = Int32(value)
        }
    }

    /// C's `(int)value` for a double operand.
    @inline(__always)
    public init(saturating value: Double) {
        if value.isNaN {
            self = 0
        } else if value >= 2_147_483_648 {
            self = .max
        } else if value <= -2_147_483_649 {
            self = .min
        } else {
            self = Int32(value)
        }
    }

    /// C's `(unsigned)a - b >> count`: the difference taken as unsigned, shifted logically, read back as `int`.
    @inline(__always)
    public static func logicalShiftedDifference(_ minuend: Int32, _ subtrahend: Int32, by count: Int32) -> Int32 {
        Int32(bitPattern: UInt32(bitPattern: minuend &- subtrahend) >> UInt32(count))
    }
}

/// Single-precision helpers with the rounding WinQuake's mathlib.c gives.
public enum CMath {
    /// `sqrt` of a float promoted to double and stored back in a float, as `Length` and `VectorNormalize` do.
    @inline(__always)
    public static func squareRoot(_ value: Float) -> Float { Float(Double(value).squareRoot()) }

    /// `Length` (mathlib.c): the sum of squares in float, its square root rounded to float.
    @inline(__always)
    public static func length(_ vector: SIMD3<Float>) -> Float {
        squareRoot(vector.x * vector.x + vector.y * vector.y + vector.z * vector.z)
    }

    /// `VectorNormalize` (mathlib.c): scales by the float reciprocal of the length; a zero vector is unchanged.
    @inline(__always)
    public static func normalized(_ vector: SIMD3<Float>) -> SIMD3<Float> {
        let length = length(vector)
        guard length != 0 else { return vector }
        let inverse = 1 / length
        return SIMD3(vector.x * inverse, vector.y * inverse, vector.z * inverse)
    }

    /// `DotProduct` (mathlib.h) in float, without fused multiply-adds.
    @inline(__always)
    public static func dot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        a.x * b.x + a.y * b.y + a.z * b.z
    }

    /// `ceil` of a float through double, stored as int.
    @inline(__always)
    public static func ceiling(_ value: Float) -> Int32 { Int32(saturating: Foundation.ceil(Double(value))) }
}

extension Float {
    /// `if (x < low) x = low; if (x > high) x = high;` in that order, as the C clamps are written.
    @inline(__always)
    public func clamped(low: Float, high: Float) -> Float {
        var value = self
        if value < low { value = low }
        if value > high { value = high }
        return value
    }
}

extension Int32 {
    /// The C clamp of an `int` against a lower then an upper limit.
    @inline(__always)
    public func clamped(low: Int32, high: Int32) -> Int32 {
        var value = self
        if value < low { value = low }
        if value > high { value = high }
        return value
    }
}

extension Int32 {
    /// `if (x > high) x = high; else if (x < low) x = low;`, the order the span drawers clamp in.
    @inline(__always)
    public func clampedHighFirst(low: Int32, high: Int32) -> Int32 {
        if self > high { return high }
        if self < low { return low }
        return self
    }
}

extension CMath {
    /// `AngleVectors` (mathlib.c): forward, right and up for pitch, yaw and roll in degrees. Each angle is scaled
    /// in double, stored as a float, and its sine and cosine are taken in double and stored as floats, as in C.
    public static func angleVectors(
        _ angles: SIMD3<Float>
    ) -> (forward: SIMD3<Float>, right: SIMD3<Float>, up: SIMD3<Float>) {
        func sineAndCosine(_ degrees: Float) -> (Float, Float) {
            let radians = Float(Double(degrees) * (Double.pi * 2 / 360))
            return (Float(Foundation.sin(Double(radians))), Float(Foundation.cos(Double(radians))))
        }
        let (sy, cy) = sineAndCosine(angles.y)
        let (sp, cp) = sineAndCosine(angles.x)
        let (sr, cr) = sineAndCosine(angles.z)
        let forward = SIMD3(cp * cy, cp * sy, -sp)
        let right = SIMD3(-1 * sr * sp * cy + -1 * cr * -sy, -1 * sr * sp * sy + -1 * cr * cy, -1 * sr * cp)
        let up = SIMD3(cr * sp * cy + -sr * -sy, cr * sp * sy + -sr * cy, cr * cp)
        return (forward, right, up)
    }

    /// `anglemod` (mathlib.c): wraps to 0..<360 in steps of 360/65536 degrees.
    public static func angleModulo(_ degrees: Float) -> Float {
        let steps = Int32(saturating: Double(degrees) * (65_536 / 360.0)) & 65_535
        return Float(360.0 / 65_536 * Double(steps))
    }

    /// `CrossProduct` (mathlib.c) in float.
    public static func cross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
    }

    /// `VectorMA` (mathlib.c): `start + scale * direction`, one multiply and one add per axis.
    public static func multiplyAdd(_ start: SIMD3<Float>, _ scale: Float, _ direction: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(start.x + scale * direction.x, start.y + scale * direction.y, start.z + scale * direction.z)
    }
}
