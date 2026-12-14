// SPDX-License-Identifier: GPL-2.0-or-later
// Vector helpers from id Software's WinQuake mathlib.c (AngleVectors, anglemod) and cl_main.c.
import Foundation

/// A namespace for the arithmetic on Quake's pitch, yaw and roll angles.
///
/// An orientation is a `SIMD3<Float>` of degrees: pitch in `x`, yaw in `y` and roll in `z`. A positive
/// pitch looks down, and yaw turns anticlockwise seen from above, starting from the world's +x axis.
/// The functions follow WinQuake's `mathlib.c` and `cl_main.c`, and round the way the C does, so that
/// the client and both renderers get the same vectors WinQuake gets.
///
/// The enumeration has no cases; call its static functions.
///
/// ```swift
/// let axes = AngleMath.axes(of: camera.angles)
/// let ahead = camera.origin + axes.forward * 64
/// ```
public enum AngleMath {
    /// The three unit vectors of an orientation, in world space.
    ///
    /// ``AngleMath/axes(of:)`` makes these. The vectors are at right angles to one another. With all
    /// three angles 0, ``forward`` is the world's +x axis, ``right`` is -y and ``up`` is +z.
    ///
    /// ```swift
    /// let axes = AngleMath.axes(of: SIMD3(0, 90, 0))
    /// // axes.forward is about (0, 1, 0): a yaw of 90 degrees faces along +y.
    /// ```
    public struct Axes: Sendable, Equatable {
        /// The unit vector that points the way the orientation faces.
        public var forward: SIMD3<Float>

        /// The unit vector that points to the orientation's right.
        public var right: SIMD3<Float>

        /// The unit vector that points out of the top of the orientation.
        public var up: SIMD3<Float>
    }

    /// Returns the forward, right and up vectors of the orientation `angles`.
    ///
    /// This is WinQuake's `AngleVectors` (`mathlib.c`), with its rounding: see
    /// ``sineAndCosine(degrees:)``.
    ///
    /// ```swift
    /// let axes = AngleMath.axes(of: camera.angles)
    /// ```
    ///
    /// - Parameter angles: The pitch, yaw and roll, in degrees.
    /// - Returns: The orientation's three unit vectors, in world space.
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

    /// Returns the sine and cosine of an angle in degrees, rounded as C rounds them.
    ///
    /// The angle is converted to radians in double precision and stored in single precision. The sine
    /// and cosine are then computed in double precision and stored in single precision. That is what
    /// the C of `AngleVectors` does with its `float` variables, and it gives slightly different
    /// results from computing in single precision throughout.
    ///
    /// ```swift
    /// let (sine, cosine) = AngleMath.sineAndCosine(degrees: 90)
    /// // sine is 1. cosine is about -4.4e-8, not 0, because 90 degrees isn't exact in radians.
    /// ```
    ///
    /// - Parameter degrees: The angle, in degrees. Any finite value is valid.
    /// - Returns: The sine, then the cosine.
    public static func sineAndCosine(degrees: Float) -> (Float, Float) {
        let radians = Float(Double(degrees) * (Double.pi * 2 / 360))
        return (Float(sin(Double(radians))), Float(cos(Double(radians))))
    }

    /// Returns the forward vector of a pitch and a yaw that are already in radians.
    ///
    /// WinQuake's `R_EntityParticles` (`r_part.c`) computes this for each particle of the bright-field
    /// sphere. Each sine and cosine is computed in double precision and stored in single precision.
    ///
    /// - Parameters:
    ///   - pitch: The pitch, in radians. A positive pitch points down.
    ///   - yaw: The yaw, in radians.
    /// - Returns: The unit vector that faces along the pitch and yaw.
    static func forward(pitch: Float, yaw: Float) -> SIMD3<Float> {
        let sinPitch = Float(sin(Double(pitch)))
        let cosPitch = Float(cos(Double(pitch)))
        return SIMD3(cosPitch * Float(cos(Double(yaw))), cosPitch * Float(sin(Double(yaw))), -sinPitch)
    }

    /// Returns the angles part of the way from `start` to `end`, turning each the short way round.
    ///
    /// `CL_RelinkEntities` (`cl_main.c`) interpolates entity angles this way. A difference of more
    /// than 180 degrees on an axis is taken as a turn of less than 180 degrees the other way. The
    /// result isn't wrapped, so it can lie outside the range of the two inputs:
    ///
    /// ```swift
    /// let halfway = AngleMath.interpolate(from: SIMD3(0, 350, 0), to: SIMD3(0, 10, 0), fraction: 0.5)
    /// // halfway.y is 360, not 180.
    /// ```
    ///
    /// - Parameters:
    ///   - start: The pitch, yaw and roll to start from, in degrees.
    ///   - end: The pitch, yaw and roll to turn towards, in degrees.
    ///   - fraction: How far to turn: 0 gives `start`, and 1 gives an orientation that faces the
    ///     same way as `end`.
    /// - Returns: The interpolated pitch, yaw and roll, in degrees.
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

    /// Returns an angle reduced to the range 0 to 360, in steps of 360/65536 degrees.
    ///
    /// This is WinQuake's `anglemod` (`mathlib.c`). The angle is truncated to a whole number of
    /// steps, so the result can be slightly less than an angle that was already in range. The result
    /// is at least 0 and less than 360.
    ///
    /// ```swift
    /// AngleMath.reduced(-90)  // 270
    /// ```
    ///
    /// - Parameter degrees: The angle to reduce, in degrees.
    /// - Returns: The same direction as an angle from 0 up to, but not including, 360 degrees.
    static func reduced(_ degrees: Float) -> Float {
        // The C multiplies in double precision: `65536/360.0` is a double constant.
        let steps = Int(Double(degrees) * (65536 / 360.0)) & 0xffff
        return Float((360.0 / 65536) * Double(steps))
    }
}
