// SPDX-License-Identifier: GPL-2.0-or-later
// Conversions that behave as the C reference does on arm64, built with -fwrapv: id Software's WinQuake
// casts floats to int freely and relies on wrapping integer arithmetic.
import Foundation

extension Int32 {
    /// Creates the integer that C's `(int)value` gives for a float on arm64 (`fcvtzs`).
    ///
    /// The conversion truncates toward zero, clamps out-of-range values and maps NaN to 0.
    ///
    /// Plain `Int32(value)` traps on NaN and out of range values; WinQuake relies on the hardware's result.
    ///
    /// ```swift
    /// Int32(saturating: Float(-1.9))  // -1
    /// Int32(saturating: Float.nan)    // 0
    /// Int32(saturating: 3e10 as Float)  // Int32.max
    /// ```
    ///
    /// - Parameter value: The float to convert.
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

    /// Creates the integer that C's `(int)value` gives for a double.
    ///
    /// The conversion truncates toward zero, clamps out-of-range values to `Int32.min` and `Int32.max`, and
    /// maps NaN to 0.
    ///
    /// - Parameter value: The double to convert.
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

    /// Returns the difference of two integers shifted right logically, as C's `(unsigned)a - b >> count`.
    ///
    /// The difference is taken as unsigned, shifted, and read back as an `int`. The subtraction wraps, and
    /// the shift fills with zeros, so a negative difference becomes a large positive number before
    /// it is shifted.
    ///
    /// ```swift
    /// Int32.logicalShiftedDifference(0, 1, by: 28)  // 15
    /// ```
    ///
    /// - Parameters:
    ///   - minuend: The value subtracted from.
    ///   - subtrahend: The value to subtract.
    ///   - count: The number of bits to shift right, from 0 to 31.
    /// - Returns: The shifted difference, reinterpreted as a signed integer.
    @inline(__always)
    public static func logicalShiftedDifference(_ minuend: Int32, _ subtrahend: Int32, by count: Int32) -> Int32 {
        Int32(bitPattern: UInt32(bitPattern: minuend &- subtrahend) >> UInt32(count))
    }
}

/// Single-precision helpers with the rounding WinQuake's mathlib.c gives.
///
/// WinQuake computes vector lengths and angles partly in double and stores the results back in floats. Code
/// that must reproduce its numbers exactly, such as physics and demo playback, calls these instead of the
/// standard library's equivalents. The enum has no cases and is never instantiated.
///
/// ```swift
/// let direction = CMath.normalized(target - origin)
/// let (forward, right, up) = CMath.angleVectors(angles)
/// ```
public enum CMath {
    /// Returns the square root of a float, taken in double and stored back in a float, as `Length` and
    /// `VectorNormalize` do with `sqrt`.
    ///
    /// - Parameter value: The float whose square root is wanted.
    /// - Returns: The square root, rounded to a float.
    @inline(__always)
    public static func squareRoot(_ value: Float) -> Float { Float(Double(value).squareRoot()) }

    /// Returns the length of a vector, as `Length` in mathlib.c does.
    ///
    /// The squares are summed in float, and the square root of the sum is rounded to a float.
    ///
    /// - Parameter vector: The vector to measure.
    /// - Returns: The vector's length.
    @inline(__always)
    public static func length(_ vector: SIMD3<Float>) -> Float {
        squareRoot(vector.x * vector.x + vector.y * vector.y + vector.z * vector.z)
    }

    /// Returns a vector scaled to unit length, as `VectorNormalize` in mathlib.c does.
    ///
    /// Each component is multiplied by the float reciprocal of the length. A zero vector is unchanged.
    ///
    /// - Parameter vector: The vector to scale to unit length.
    /// - Returns: The scaled vector, or `vector` itself when its length is 0.
    @inline(__always)
    public static func normalized(_ vector: SIMD3<Float>) -> SIMD3<Float> {
        let length = length(vector)
        guard length != 0 else { return vector }
        let inverse = 1 / length
        return SIMD3(vector.x * inverse, vector.y * inverse, vector.z * inverse)
    }

    /// Returns the dot product of two vectors in float, without fused multiply-adds, as `DotProduct` in
    /// mathlib.h does.
    ///
    /// - Parameters:
    ///   - a: The first vector.
    ///   - b: The second vector.
    /// - Returns: The dot product.
    @inline(__always)
    public static func dot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        a.x * b.x + a.y * b.y + a.z * b.z
    }

    /// Returns a float rounded up to an integer, as C's `ceil` on a double stored in an `int`.
    ///
    /// - Parameter value: The float to round up.
    /// - Returns: The smallest integer not less than `value`, as an `Int32` that saturates for
    ///   out-of-range values and is 0 for NaN.
    @inline(__always)
    public static func ceiling(_ value: Float) -> Int32 { Int32(saturating: Foundation.ceil(Double(value))) }
}

extension Float {
    /// Returns the value limited to `low` and then to `high`, in the order the C clamps are written.
    ///
    /// The C is `if (x < low) x = low; if (x > high) x = high;`. The order matters when `low` is greater than
    /// `high`: the result is then `high`. It also leaves NaN unchanged, because both comparisons are false.
    ///
    /// - Parameters:
    ///   - low: The lower limit.
    ///   - high: The upper limit.
    /// - Returns: The value, raised to `low` if below it, then lowered to `high` if above it.
    @inline(__always)
    public func clamped(low: Float, high: Float) -> Float {
        var value = self
        if value < low { value = low }
        if value > high { value = high }
        return value
    }
}

extension Int32 {
    /// Returns the value limited to `low` and then to `high`, as C clamps an `int`.
    ///
    /// The order matters when `low` is greater than `high`: the result is then `high`.
    ///
    /// - Parameters:
    ///   - low: The lower limit.
    ///   - high: The upper limit.
    /// - Returns: The value, raised to `low` if below it, then lowered to `high` if above it.
    @inline(__always)
    public func clamped(low: Int32, high: Int32) -> Int32 {
        var value = self
        if value < low { value = low }
        if value > high { value = high }
        return value
    }
}

extension Int32 {
    /// Returns the value limited to `high` or else to `low`, in the order the span drawers clamp.
    ///
    /// The C is `if (x > high) x = high; else if (x < low) x = low;`. The order matters when `low` is greater
    /// than `high`: the result is then `low`.
    ///
    /// - Parameters:
    ///   - low: The lower limit.
    ///   - high: The upper limit.
    /// - Returns: The value, lowered to `high` if above it, otherwise raised to `low` if below it.
    @inline(__always)
    public func clampedHighFirst(low: Int32, high: Int32) -> Int32 {
        if self > high { return high }
        if self < low { return low }
        return self
    }
}

extension CMath {
    /// Returns the forward, right and up vectors for a pitch, yaw and roll in degrees, as `AngleVectors` in
    /// mathlib.c does.
    ///
    /// Each angle is scaled in double, stored as a float, and its sine and cosine are taken in double and
    /// stored as floats, as in C.
    ///
    /// ```swift
    /// let (forward, right, up) = CMath.angleVectors(SIMD3(pitch, yaw, roll))
    /// ```
    ///
    /// - Parameter angles: The pitch in `x`, yaw in `y` and roll in `z`, in degrees.
    /// - Returns: Unit vectors pointing forward, to the right and up from the viewpoint.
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

    /// Wraps an angle to `0..<360` in steps of 360/65536 degrees, as `anglemod` in mathlib.c does.
    ///
    /// ```swift
    /// CMath.angleModulo(-90)  // 270
    /// ```
    ///
    /// - Parameter degrees: An angle in degrees, of any size.
    /// - Returns: The angle rounded down to a multiple of 360/65536 and wrapped into 0 up to 360.
    public static func angleModulo(_ degrees: Float) -> Float {
        let steps = Int32(saturating: Double(degrees) * (65_536 / 360.0)) & 65_535
        return Float(360.0 / 65_536 * Double(steps))
    }

    /// Returns the cross product of two vectors in float, as `CrossProduct` in mathlib.c does.
    ///
    /// - Parameters:
    ///   - a: The first vector.
    ///   - b: The second vector.
    /// - Returns: The vector perpendicular to both, by the right-hand rule.
    public static func cross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
    }

    /// Returns `start + scale * direction`, with one multiply and one add per axis (`VectorMA` in mathlib.c).
    ///
    /// ```swift
    /// let end = CMath.multiplyAdd(origin, frameTime, velocity)
    /// ```
    ///
    /// - Parameters:
    ///   - start: The point to move from.
    ///   - scale: How far to move along `direction`.
    ///   - direction: The direction to move in.
    /// - Returns: `start` plus `scale` times `direction`.
    public static func multiplyAdd(_ start: SIMD3<Float>, _ scale: Float, _ direction: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(start.x + scale * direction.x, start.y + scale * direction.y, start.z + scale * direction.z)
    }
}
