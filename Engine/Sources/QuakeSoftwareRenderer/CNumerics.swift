// SPDX-License-Identifier: GPL-2.0-or-later
// Conversions that behave as the C reference does on arm64, built with -fwrapv: id Software's WinQuake
// casts floats to int freely and relies on wrapping integer arithmetic.
import Foundation

extension Int32 {
    /// C's `(int)value` on arm64 (`fcvtzs`): truncates toward zero, clamps out-of-range values and maps NaN to 0.
    @inline(__always)
    init(saturating value: Float) {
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
    init(saturating value: Double) {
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
    static func logicalShiftedDifference(_ minuend: Int32, _ subtrahend: Int32, by count: Int32) -> Int32 {
        Int32(bitPattern: UInt32(bitPattern: minuend &- subtrahend) >> UInt32(count))
    }
}

/// Single-precision helpers with the rounding WinQuake's mathlib.c gives.
enum CMath {
    /// `sqrt` of a float promoted to double and stored back in a float, as `Length` and `VectorNormalize` do.
    @inline(__always)
    static func squareRoot(_ value: Float) -> Float { Float(Double(value).squareRoot()) }

    /// `Length` (mathlib.c): the sum of squares in float, its square root rounded to float.
    @inline(__always)
    static func length(_ vector: SIMD3<Float>) -> Float {
        squareRoot(vector.x * vector.x + vector.y * vector.y + vector.z * vector.z)
    }

    /// `VectorNormalize` (mathlib.c): scales by the float reciprocal of the length; a zero vector is unchanged.
    @inline(__always)
    static func normalized(_ vector: SIMD3<Float>) -> SIMD3<Float> {
        let length = length(vector)
        guard length != 0 else { return vector }
        let inverse = 1 / length
        return SIMD3(vector.x * inverse, vector.y * inverse, vector.z * inverse)
    }

    /// `DotProduct` (mathlib.h) in float, without fused multiply-adds.
    @inline(__always)
    static func dot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        a.x * b.x + a.y * b.y + a.z * b.z
    }

    /// `ceil` of a float through double, stored as int.
    @inline(__always)
    static func ceiling(_ value: Float) -> Int32 { Int32(saturating: Foundation.ceil(Double(value))) }
}

extension Float {
    /// `if (x < low) x = low; if (x > high) x = high;` in that order, as the C clamps are written.
    @inline(__always)
    func clamped(low: Float, high: Float) -> Float {
        var value = self
        if value < low { value = low }
        if value > high { value = high }
        return value
    }
}

extension Int32 {
    /// The C clamp of an `int` against a lower then an upper limit.
    @inline(__always)
    func clamped(low: Int32, high: Int32) -> Int32 {
        var value = self
        if value < low { value = low }
        if value > high { value = high }
        return value
    }
}

extension Int32 {
    /// `if (x > high) x = high; else if (x < low) x = low;`, the order the span drawers clamp in.
    @inline(__always)
    func clampedHighFirst(low: Int32, high: Int32) -> Int32 {
        if self > high { return high }
        if self < low { return low }
        return self
    }
}
