// SPDX-License-Identifier: GPL-2.0-or-later
// The camera follows id Software's WinQuake r_misc.c (R_SetupFrame), r_main.c (R_ViewChanged), r_bsp.c
// (R_RotateBmodel) and r_alias.c (R_AliasSetUpTransform).
import Metal
import QuakeClient
import QuakeSoftwareRenderer
import simd

/// The conventions that take Quake's coordinates to Metal's clip space.
///
/// Every convention the GPU path depends on is decided here and nowhere else. The enum has no cases; it
/// is a namespace for the constants and the matrices that follow from them.
///
/// - **Axes.** Quake looks along +X with +Y to the left and +Z up. A camera's `AngleMath` axes give forward,
///   right and up; clip space puts right at +x, up at +y and forward into the depth.
/// - **Projection.** The same as the software renderer's: a pixel's centre sees exactly the ray WinQuake's
///   pixel of that column and row sees (`xcenter`, `xscale`, `yscale` of `ViewProjection`).
/// - **Depth.** 0 at the near plane, 1 at the far plane; nearer is smaller and passes `.less`.
/// - **Winding.** Front faces turn counter-clockwise on screen. World faces are built that way round from
///   their facing normal; alias triangles, which WinQuake keeps when they turn the other way, are reversed.
/// - **Texture origin.** Row 0 of every screen-sized texture is the top row of the screen, as in WinQuake's
///   framebuffer, and Metal's window coordinates start at the top left too.
///
/// ```swift
/// let worldToClip = ClipSpace.worldToClip(camera: frame.camera, projection: view.projection)
/// let modelToWorld = ClipSpace.brushModelToWorld(origin: pose.origin, angles: pose.angles)
/// let modelToClip = worldToClip * modelToWorld
/// ```
package enum ClipSpace {
    /// The nearest distance drawn, in world units along the camera's forward axis.
    ///
    /// The player's box keeps the eye 16 units from any wall, so nothing in a level comes this close.
    package static let nearPlane: Float = 1

    /// The farthest distance drawn, in world units along the camera's forward axis.
    ///
    /// The value is beyond the diagonal of the largest map WinQuake allows (±4096 on each axis).
    package static let farPlane: Float = 16384

    /// The way round a triangle's corners turn on screen when the triangle faces the camera.
    package static let frontFaceWinding = MTLWinding.counterClockwise

    /// The far end of the depth range the view weapon is drawn into, where the world's range ends at 1.
    ///
    /// The view weapon's depth is squeezed into the front third of the range, so it is drawn over the world
    /// as WinQuake's triple inverse depth draws it.
    package static let viewWeaponDepthRange: Float = 1.0 / 3

    /// Returns the depth Metal stores for a point `distance` units in front of the camera.
    ///
    /// ```swift
    /// ClipSpace.depth(atDistance: ClipSpace.nearPlane)  // 0
    /// ClipSpace.depth(atDistance: ClipSpace.farPlane)   // 1
    /// ```
    ///
    /// - Parameter distance: The point's distance along the camera's forward axis, in world units. It must
    ///   not be 0.
    /// - Returns: The depth, from 0 at ``nearPlane`` to 1 at ``farPlane``.
    package static func depth(atDistance distance: Float) -> Float {
        farPlane / (farPlane - nearPlane) * (1 - nearPlane / distance)
    }

    /// Returns the matrix that takes a position in the world to clip space for `camera`.
    ///
    /// Clip space covers the view rectangle that `projection` describes, so the caller sets the viewport
    /// to that rectangle. After the divide by `w`, which is the distance along the camera's forward axis,
    /// `x` runs from -1 at the rectangle's left edge to 1 at its right, `y` from -1 at the bottom to 1 at
    /// the top, and `z` is ``depth(atDistance:)``.
    ///
    /// ```swift
    /// let worldToClip = ClipSpace.worldToClip(camera: frame.camera, projection: view.projection)
    /// ```
    ///
    /// - Parameters:
    ///   - camera: The viewpoint: its position, and its pitch, yaw and roll in degrees.
    ///   - projection: The view rectangle and WinQuake's projection scales for it.
    /// - Returns: The world-to-clip matrix.
    package static func worldToClip(camera: Camera, projection: ViewProjection) -> simd_float4x4 {
        let axes = AngleMath.axes(of: camera.angles)
        let rect = projection.rect
        let horizontal = 2 * projection.xScale / Float(rect.width)
        let vertical = 2 * projection.yScale / Float(rect.height)
        let depthScale = farPlane / (farPlane - nearPlane)
        let eye = camera.origin
        func row(_ axis: SIMD3<Float>) -> SIMD4<Float> { SIMD4(axis, -dot(axis, eye)) }
        var depthRow = row(axes.forward) * depthScale
        depthRow.w -= nearPlane * depthScale
        return simd_float4x4(rows: [row(axes.right) * horizontal, row(axes.up) * vertical, depthRow, row(axes.forward)])
    }

    /// Returns the matrix that takes a position in a brush entity's model space to the world.
    ///
    /// The rotation is the inverse of the one WinQuake's `R_RotateBmodel` (`r_bsp.c`) applies to the view:
    /// yaw, then pitch, then roll.
    ///
    /// ```swift
    /// let modelToWorld = ClipSpace.brushModelToWorld(origin: pose.origin, angles: pose.angles)
    /// ```
    ///
    /// - Parameters:
    ///   - origin: The entity's position in the world.
    ///   - angles: The entity's pitch, yaw and roll, in degrees.
    /// - Returns: The model-to-world matrix.
    package static func brushModelToWorld(origin: SIMD3<Float>, angles: SIMD3<Float>) -> simd_float4x4 {
        let yaw = angles.y * .pi / 180
        let pitch = angles.x * .pi / 180
        let roll = angles.z * .pi / 180
        let yawRows = simd_float3x3(
            rows: [SIMD3(cos(yaw), sin(yaw), 0), SIMD3(-sin(yaw), cos(yaw), 0), SIMD3(0, 0, 1)])
        let pitchRows = simd_float3x3(
            rows: [SIMD3(cos(pitch), 0, -sin(pitch)), SIMD3(0, 1, 0), SIMD3(sin(pitch), 0, cos(pitch))])
        let rollRows = simd_float3x3(
            rows: [SIMD3(1, 0, 0), SIMD3(0, cos(roll), sin(roll)), SIMD3(0, -sin(roll), cos(roll))])
        // WinQuake rotates the view into the model with these rows; the model goes back with the transpose.
        let worldToModel = rollRows * pitchRows * yawRows
        return affine(worldToModel.transpose, origin: origin)
    }

    /// Returns the matrix that takes a position in an alias model's space to the world.
    ///
    /// The model's space is in world units: the caller has already scaled and offset the model's packed
    /// vertices. Alias models pitch the opposite way to everything else, as WinQuake's
    /// `R_AliasSetUpTransform` (`r_alias.c`) negates the pitch.
    ///
    /// ```swift
    /// let modelToClip = worldToClip * ClipSpace.aliasModelToWorld(origin: pose.origin, angles: pose.angles)
    /// ```
    ///
    /// - Parameters:
    ///   - origin: The entity's position in the world.
    ///   - angles: The entity's pitch, yaw and roll, in degrees.
    /// - Returns: The model-to-world matrix.
    package static func aliasModelToWorld(origin: SIMD3<Float>, angles: SIMD3<Float>) -> simd_float4x4 {
        let axes = AngleMath.axes(of: SIMD3(-angles.x, angles.y, angles.z))
        return affine(simd_float3x3(columns: (axes.forward, -axes.right, axes.up)), origin: origin)
    }

    /// Returns a world point's position in a brush entity's model space.
    ///
    /// The frame plan uses it to put the eye in a model's space, so that the model's faces can be tested
    /// for facing the eye without moving each face into the world.
    ///
    /// ```swift
    /// let eye = ClipSpace.modelPoint(ofWorld: frame.camera.origin, modelToWorld: entity.modelToWorld)
    /// ```
    ///
    /// - Parameters:
    ///   - point: A position in the world.
    ///   - modelToWorld: The entity's model-to-world matrix, from ``brushModelToWorld(origin:angles:)``.
    /// - Returns: The same position in the model's space.
    package static func modelPoint(ofWorld point: SIMD3<Float>, modelToWorld: simd_float4x4) -> SIMD3<Float> {
        let local = modelToWorld.inverse * SIMD4(point, 1)
        return SIMD3(local.x, local.y, local.z)
    }

    /// Returns the 4 by 4 matrix that applies `rotation` and then moves the result to `origin`.
    ///
    /// - Parameters:
    ///   - rotation: The rotation from model space to the world.
    ///   - origin: The model's position in the world.
    /// - Returns: The model-to-world matrix.
    private static func affine(_ rotation: simd_float3x3, origin: SIMD3<Float>) -> simd_float4x4 {
        simd_float4x4(
            columns: (
                SIMD4(rotation.columns.0, 0), SIMD4(rotation.columns.1, 0), SIMD4(rotation.columns.2, 0),
                SIMD4(origin, 1)
            ))
    }
}
