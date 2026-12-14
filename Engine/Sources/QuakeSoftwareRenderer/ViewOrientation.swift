// SPDX-License-Identifier: GPL-2.0-or-later
// The per-frame view axes and frustum follow id Software's WinQuake r_misc.c (R_SetupFrame,
// R_TransformFrustum, TransformVector, R_SetUpFrustumIndexes), r_bsp.c (R_RotateBmodel, R_EntityRotate)
// and mathlib.c (R_ConcatRotations).
import Foundation
import QuakeClient
import QuakeFoundation

/// A plane of the view frustum in world space (`clipplane_t`).
///
/// A point is inside the plane's side of the frustum when the dot product of the point and ``normal`` is
/// greater than ``distance``. ``ViewOrientation`` keeps four of them, one for each side of the screen.
///
/// ```swift
/// let plane = view.clipPlanes[0]
/// let isInside = CMath.dot(point, plane.normal) - plane.distance > 0
/// ```
package struct ClipPlane: Sendable {
    /// The plane's normal, pointing into the frustum.
    package var normal = SIMD3<Float>.zero

    /// The dot product of ``normal`` with the camera's position, so the plane passes through the camera.
    ///
    /// ``ViewOrientation`` uses the position relative to the model being drawn (``ViewOrientation/modelOrigin``).
    package var distance: Float = 0
}

/// The camera axes the 3D view projects with, and the frustum they define.
///
/// Brush entities rotate these axes in place while their faces are emitted, then restore the copies taken
/// at the start of the frame, exactly as WinQuake's `vpn`, `vright`, `vup` and `modelorg` globals behave.
///
/// The renderer makes one at the start of each frame from the camera. While it draws the faces of a moving
/// brush entity it calls ``rotate(by:screenEdges:)``, which turns ``forward``, ``right``, ``up`` and
/// ``modelOrigin`` and rebuilds ``clipPlanes``; ``restoreBase(screenEdges:)`` then puts back the copies in
/// the `base` properties. ``frustumIndexes`` pick the box corners to test against each plane.
///
/// ```swift
/// view = ViewOrientation(camera: frame.camera, screenEdges: projection.screenEdges)
/// view.rotate(by: entity.angles, screenEdges: projection.screenEdges)
/// let cameraSpace = view.transform(point)
/// view.restoreBase(screenEdges: projection.screenEdges)
/// ```
package struct ViewOrientation: Sendable {
    /// The camera position in world space (`r_origin`).
    package var origin = SIMD3<Float>.zero

    /// The direction the camera looks (`vpn`), as a unit vector in world space.
    package var forward = SIMD3<Float>.zero

    /// The direction to the camera's right (`vright`), as a unit vector in world space.
    package var right = SIMD3<Float>.zero

    /// The direction above the camera (`vup`), as a unit vector in world space.
    package var up = SIMD3<Float>.zero

    /// The camera position relative to the model being drawn (`modelorg`).
    package var modelOrigin = SIMD3<Float>.zero

    /// The value ``forward`` had at the start of the frame, before any entity rotated it.
    package var baseForward = SIMD3<Float>.zero

    /// The value ``right`` had at the start of the frame, before any entity rotated it.
    package var baseRight = SIMD3<Float>.zero

    /// The value ``up`` had at the start of the frame, before any entity rotated it.
    package var baseUp = SIMD3<Float>.zero

    /// The value ``modelOrigin`` had at the start of the frame, before any entity rotated it.
    package var baseModelOrigin = SIMD3<Float>.zero

    /// Left, right, top and bottom planes (`view_clipplanes`).
    package var clipPlanes: [4 of ClipPlane] = .init(repeating: ClipPlane())

    /// For each clip plane, which corner of a box (as indices into min-then-max bounds) is nearest and farthest.
    ///
    /// Each entry has six indexes into an array of a box's minimum x, y and z followed by its maximum x, y
    /// and z. The first three pick the corner furthest in front of the plane, which rejects the box when even
    /// it is behind; the last three pick the corner furthest behind, which accepts the box for that plane
    /// when even it is in front.
    package var frustumIndexes: [4 of [6 of Int]] = .init(repeating: .init(repeating: 0))

    /// The rows of the current brush entity's rotation (`entity_rotation`).
    package var entityRotation: [3 of SIMD3<Float>] = .init(repeating: .zero)

    /// Creates the axes and frustum for a camera (R_SetupFrame's part).
    ///
    /// The result's `base` properties are copies of the new axes and model origin, ready for
    /// ``restoreBase(screenEdges:)``.
    ///
    /// - Parameters:
    ///   - camera: The camera's position and angles.
    ///   - screenEdges: The normals of the frustum's four sides in camera space
    ///     (``ViewProjection/screenEdges``).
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

    /// Returns a world-space direction in camera space (`TransformVector`).
    ///
    /// - Parameter vector: The direction in world space.
    /// - Returns: The components of `vector` along ``right``, ``up`` and ``forward``, in that order.
    @inline(__always)
    package func transform(_ vector: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(CMath.dot(vector, right), CMath.dot(vector, up), CMath.dot(vector, forward))
    }

    /// Rebuilds ``clipPlanes`` by turning the screen edges into the current axes (`R_TransformFrustum`).
    ///
    /// Each plane passes through ``modelOrigin``. The method leaves ``frustumIndexes`` as they are; only
    /// ``setUpFrustumIndexes()`` changes them.
    ///
    /// - Parameter screenEdges: The normals of the frustum's four sides in camera space.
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

    /// Works out ``frustumIndexes`` from the current ``clipPlanes`` (`R_SetUpFrustumIndexes`).
    ///
    /// For each plane and axis, the signs of the plane's normal pick the box corner furthest in front, which
    /// rejects the box when even it is behind, and the corner furthest behind, which accepts the box when
    /// even it is in front.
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
    ///
    /// - Parameter screenEdges: The normals of the frustum's four sides in camera space.
    package mutating func restoreBase(screenEdges: [4 of SIMD3<Float>]) {
        forward = baseForward
        up = baseUp
        right = baseRight
        modelOrigin = baseModelOrigin
        transformFrustum(screenEdges: screenEdges)
    }

    /// Rotates the view into a brush entity's own space (`R_RotateBmodel`).
    ///
    /// Yaw, then pitch, then roll are applied to the model origin, the axes and the frustum, and the rotation
    /// is kept in ``entityRotation`` for ``rotated(_:)``. Call ``restoreBase(screenEdges:)`` when the entity
    /// is done.
    ///
    /// - Parameters:
    ///   - angles: The entity's angles in degrees: pitch in `x`, yaw in `y` and roll in `z`.
    ///   - screenEdges: The normals of the frustum's four sides in camera space.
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

    /// Returns a vector multiplied by the entity rotation (`R_EntityRotate`).
    ///
    /// - Parameter vector: The vector to rotate.
    /// - Returns: The dot product of `vector` with each row of ``entityRotation``, as a vector.
    @inline(__always)
    package func rotated(_ vector: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(
            CMath.dot(entityRotation[0], vector), CMath.dot(entityRotation[1], vector),
            CMath.dot(entityRotation[2], vector))
    }

    /// Returns the sine and cosine of an angle in degrees.
    ///
    /// The angle is converted as `angle * M_PI*2 / 360`, evaluated left to right in double and then stored in a
    /// float, as WinQuake's C does, so the results match its.
    ///
    /// - Parameter degrees: The angle in degrees.
    /// - Returns: The sine, then the cosine.
    private static func sineAndCosine(_ degrees: Float) -> (Float, Float) {
        let radians = Float(Double(degrees) * Double.pi * 2 / 360)
        return (Float(sin(Double(radians))), Float(cos(Double(radians))))
    }

    /// Returns the product of two 3 by 3 rotation matrices (`R_ConcatRotations`), each element summed in float.
    ///
    /// - Parameters:
    ///   - first: The left matrix, as three rows.
    ///   - second: The right matrix, as three rows.
    /// - Returns: `first` times `second`, as three rows.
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
