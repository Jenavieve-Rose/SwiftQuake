// SPDX-License-Identifier: GPL-2.0-or-later
// The per-frame view axes and frustum follow id Software's WinQuake r_misc.c (R_SetupFrame,
// R_TransformFrustum, TransformVector, R_SetUpFrustumIndexes), r_bsp.c (R_RotateBmodel, R_EntityRotate)
// and mathlib.c (R_ConcatRotations).
import Foundation
import QuakeClient
import QuakeFoundation

/// A plane of the view frustum in world space (`clipplane_t`).
package struct ClipPlane: Sendable {
    package var normal = SIMD3<Float>.zero
    package var distance: Float = 0
}

/// The camera axes the 3D view projects with, and the frustum they define.
///
/// Brush entities rotate these axes in place while their faces are emitted, then restore the copies taken
/// at the start of the frame, exactly as WinQuake's `vpn`, `vright`, `vup` and `modelorg` globals behave.
package struct ViewOrientation: Sendable {
    /// The camera position (`r_origin`).
    package var origin = SIMD3<Float>.zero
    package var forward = SIMD3<Float>.zero
    package var right = SIMD3<Float>.zero
    package var up = SIMD3<Float>.zero
    /// The camera position relative to the model being drawn (`modelorg`).
    package var modelOrigin = SIMD3<Float>.zero
    package var baseForward = SIMD3<Float>.zero
    package var baseRight = SIMD3<Float>.zero
    package var baseUp = SIMD3<Float>.zero
    package var baseModelOrigin = SIMD3<Float>.zero
    /// Left, right, top and bottom planes (`view_clipplanes`).
    package var clipPlanes: [4 of ClipPlane] = .init(repeating: ClipPlane())
    /// For each clip plane, which corner of a box (as indices into min-then-max bounds) is nearest and farthest.
    package var frustumIndexes: [4 of [6 of Int]] = .init(repeating: .init(repeating: 0))
    /// The rows of the current brush entity's rotation (`entity_rotation`).
    package var entityRotation: [3 of SIMD3<Float>] = .init(repeating: .zero)

    /// R_SetupFrame's part: the axes of the camera angles, the frustum and its saved copy.
    package init(camera: Camera, screenEdges: [4 of SIMD3<Float>]) {
        let axes = AngleMath.axes(of: camera.angles)
        origin = camera.origin
        modelOrigin = camera.origin
        forward = axes.forward
        right = axes.right
        up = axes.up
        transformFrustum(screenEdges: screenEdges)
        baseForward = forward
        baseRight = right
        baseUp = up
        baseModelOrigin = modelOrigin
        setUpFrustumIndexes()
    }

    /// TransformVector: a world-space direction in camera space (right, up, forward).
    @inline(__always)
    package func transform(_ vector: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(CMath.dot(vector, right), CMath.dot(vector, up), CMath.dot(vector, forward))
    }

    /// R_TransformFrustum: the screen edges rotated into the current axes.
    package mutating func transformFrustum(screenEdges: [4 of SIMD3<Float>]) {
        for index in 0..<4 {
            let edge = screenEdges[index]
            let along = SIMD3<Float>(edge.z, -edge.x, edge.y)
            let normal = SIMD3<Float>(
                along.y * right.x + along.z * up.x + along.x * forward.x,
                along.y * right.y + along.z * up.y + along.x * forward.y,
                along.y * right.z + along.z * up.z + along.x * forward.z)
            clipPlanes[index] = ClipPlane(normal: normal, distance: CMath.dot(modelOrigin, normal))
        }
    }

    /// R_SetUpFrustumIndexes: per plane and axis, the box corner furthest behind (reject) and in front (accept).
    package mutating func setUpFrustumIndexes() {
        for plane in 0..<4 {
            var indexes: [6 of Int] = .init(repeating: 0)
            for axis in 0..<3 {
                let isNegative = clipPlanes[plane].normal[axis] < 0
                indexes[axis] = isNegative ? axis : axis + 3
                indexes[axis + 3] = isNegative ? axis + 3 : axis
            }
            frustumIndexes[plane] = indexes
        }
    }

    /// Puts back the axes and model origin saved at the start of the frame, and the frustum they give.
    package mutating func restoreBase(screenEdges: [4 of SIMD3<Float>]) {
        forward = baseForward
        up = baseUp
        right = baseRight
        modelOrigin = baseModelOrigin
        transformFrustum(screenEdges: screenEdges)
    }

    /// R_RotateBmodel: yaw, then pitch, then roll, applied to the model origin, the axes and the frustum.
    package mutating func rotate(by angles: SIMD3<Float>, screenEdges: [4 of SIMD3<Float>]) {
        let (sinYaw, cosYaw) = Self.sineAndCosine(angles.y)
        let yaw: [3 of SIMD3<Float>] = [SIMD3(cosYaw, sinYaw, 0), SIMD3(-sinYaw, cosYaw, 0), SIMD3(0, 0, 1)]
        let (sinPitch, cosPitch) = Self.sineAndCosine(angles.x)
        let pitch: [3 of SIMD3<Float>] = [
            SIMD3(cosPitch, 0, -sinPitch), SIMD3(0, 1, 0), SIMD3(sinPitch, 0, cosPitch),
        ]
        let yawThenPitch = Self.concatenate(pitch, yaw)
        let (sinRoll, cosRoll) = Self.sineAndCosine(angles.z)
        let roll: [3 of SIMD3<Float>] = [SIMD3(1, 0, 0), SIMD3(0, cosRoll, sinRoll), SIMD3(0, -sinRoll, cosRoll)]
        entityRotation = Self.concatenate(roll, yawThenPitch)
        modelOrigin = rotated(modelOrigin)
        forward = rotated(forward)
        right = rotated(right)
        up = rotated(up)
        transformFrustum(screenEdges: screenEdges)
    }

    /// R_EntityRotate: a vector multiplied by the entity rotation.
    @inline(__always)
    package func rotated(_ vector: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(
            CMath.dot(entityRotation[0], vector), CMath.dot(entityRotation[1], vector),
            CMath.dot(entityRotation[2], vector))
    }

    // `angle * M_PI*2 / 360` is evaluated left to right in double, then stored in a float.
    private static func sineAndCosine(_ degrees: Float) -> (Float, Float) {
        let radians = Float(Double(degrees) * Double.pi * 2 / 360)
        return (Float(sin(Double(radians))), Float(cos(Double(radians))))
    }

    // R_ConcatRotations: first times second, each element summed in float.
    private static func concatenate(_ first: [3 of SIMD3<Float>], _ second: [3 of SIMD3<Float>])
        -> [3 of SIMD3<Float>]
    {
        var result: [3 of SIMD3<Float>] = .init(repeating: .zero)
        for row in 0..<3 {
            for column in 0..<3 {
                result[row][column] =
                    first[row][0] * second[0][column] + first[row][1] * second[1][column]
                    + first[row][2] * second[2][column]
            }
        }
        return result
    }
}
