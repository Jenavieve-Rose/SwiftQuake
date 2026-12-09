// SPDX-License-Identifier: GPL-2.0-or-later
// The camera follows id Software's WinQuake r_misc.c (R_SetupFrame), r_main.c (R_ViewChanged), r_bsp.c
// (R_RotateBmodel) and r_alias.c (R_AliasSetUpTransform).
import Metal
import QuakeClient
import QuakeSoftwareRenderer
import simd

/// Where Quake's coordinates meet Metal's. Every convention the GPU path depends on is decided here and
/// nowhere else.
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
package enum ClipSpace {
    /// The nearest distance drawn. The player's box keeps the eye 16 units from any wall.
    package static let nearPlane: Float = 1
    /// Beyond the diagonal of the largest map WinQuake allows (±4096 on each axis).
    package static let farPlane: Float = 16384
    package static let frontFaceWinding = MTLWinding.counterClockwise
    /// The view weapon's depth is squeezed into the front third of the range, so it is drawn over the world
    /// as WinQuake's triple inverse depth draws it.
    package static let viewWeaponDepthRange: Float = 1.0 / 3

    /// The depth Metal stores for a point `distance` units in front of the camera.
    package static func depth(atDistance distance: Float) -> Float {
        farPlane / (farPlane - nearPlane) * (1 - nearPlane / distance)
    }

    /// World space to clip space for `camera` drawn into the view rectangle `projection` describes.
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

    /// A brush entity's model space to world space: R_RotateBmodel's yaw, pitch and roll, inverted.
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

    /// An alias model's space (already scaled and offset into units) to world space. Alias models pitch the
    /// opposite way to everything else, as R_AliasSetUpTransform negates the pitch.
    package static func aliasModelToWorld(origin: SIMD3<Float>, angles: SIMD3<Float>) -> simd_float4x4 {
        let axes = AngleMath.axes(of: SIMD3(-angles.x, angles.y, angles.z))
        return affine(simd_float3x3(columns: (axes.forward, -axes.right, axes.up)), origin: origin)
    }

    /// A world point in a brush entity's own frame, given the entity's model-to-world transform; used to put the
    /// eye in the model's frame for back-face tests.
    package static func modelPoint(ofWorld point: SIMD3<Float>, modelToWorld: simd_float4x4) -> SIMD3<Float> {
        let local = modelToWorld.inverse * SIMD4(point, 1)
        return SIMD3(local.x, local.y, local.z)
    }

    private static func affine(_ rotation: simd_float3x3, origin: SIMD3<Float>) -> simd_float4x4 {
        simd_float4x4(
            columns: (
                SIMD4(rotation.columns.0, 0), SIMD4(rotation.columns.1, 0), SIMD4(rotation.columns.2, 0),
                SIMD4(origin, 1)
            ))
    }
}
