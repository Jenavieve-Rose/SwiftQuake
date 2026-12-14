// SPDX-License-Identifier: GPL-2.0-or-later
// Texture gradients across the screen follow id Software's WinQuake d_edge.c (D_CalcGradients) and the
// d_local.h globals (d_sdivzstepu, sadjust, bbextents…).
import QuakeAssets
import QuakeFoundation

/// How texture coordinates over depth, and inverse depth, change across the screen for one surface.
///
/// A face is flat, so its texture coordinates divided by depth (`s/z`, `t/z`) and its inverse depth (`1/z`)
/// each change linearly across the screen: a value at screen position `(u, v)` is
/// `origin + u * stepU + v * stepV`. The span loops (``SpanDrawing``) evaluate those planes, divide to get
/// the true texture position, and step between divisions. A value is made from a scanned surface, which
/// gives the inverse-depth plane, and then
/// ``calculate(surface:textureVectors:mipLevel:view:projection:transformedOrigin:)`` adds the texture
/// planes (`D_CalcGradients`, `d_edge.c`; the `d_sdivzstepu`, `sadjust` and `bbextents` family in
/// `d_local.h`).
///
/// ```swift
/// var gradients = SpanGradients(surface: surface)
/// gradients.calculate(
///     surface: face, textureVectors: vectors, mipLevel: mipLevel, view: view, projection: projection,
///     transformedOrigin: transformedOrigin)
/// ```
struct SpanGradients: Sendable {
    /// How much `s/z` changes per screen pixel across (`d_sdivzstepu`).
    var sOverZStepU: Float = 0

    /// How much `t/z` changes per screen pixel across (`d_tdivzstepu`).
    var tOverZStepU: Float = 0

    /// How much `s/z` changes per screen pixel down (`d_sdivzstepv`).
    var sOverZStepV: Float = 0

    /// How much `t/z` changes per screen pixel down (`d_tdivzstepv`).
    var tOverZStepV: Float = 0

    /// The value of `s/z` at screen position (0, 0) (`d_sdivzorigin`).
    var sOverZOrigin: Float = 0

    /// The value of `t/z` at screen position (0, 0) (`d_tdivzorigin`).
    var tOverZOrigin: Float = 0

    /// How much `1/z` changes per screen pixel across.
    var inverseDepthStepU: Float = 0

    /// How much `1/z` changes per screen pixel down.
    var inverseDepthStepV: Float = 0

    /// The value of `1/z` at screen position (0, 0).
    var inverseDepthOrigin: Float = 0

    /// The 16.16 fixed-point offset that moves `s` to the cached surface's corner (`sadjust`).
    var sAdjust: Int32 = 0

    /// The 16.16 fixed-point offset that moves `t` to the cached surface's corner (`tadjust`).
    var tAdjust: Int32 = 0

    /// The largest `s` inside the cached surface, in 16.16 fixed point (`bbextents`).
    var sExtent: Int32 = 0

    /// The largest `t` inside the cached surface, in 16.16 fixed point (`bbextentt`).
    var tExtent: Int32 = 0

    /// Creates gradients holding the inverse-depth plane of a scanned surface.
    ///
    /// The texture planes and offsets start at 0 until
    /// ``calculate(surface:textureVectors:mipLevel:view:projection:transformedOrigin:)`` fills them in.
    ///
    /// - Parameter surface: The scanned surface, whose inverse-depth steps and origin are copied.
    init(surface: ScanSurface) {
        inverseDepthStepU = surface.inverseDepthStepU
        inverseDepthStepV = surface.inverseDepthStepV
        inverseDepthOrigin = surface.inverseDepthOrigin
    }

    /// Fills in the texture planes and offsets of a face at a mip level.
    ///
    /// This is `D_CalcGradients` (`d_edge.c`). The planes are for the face seen from `transformedOrigin`,
    /// which is the camera relative to the entity, in camera axes. The inverse-depth plane is left as it
    /// was.
    ///
    /// - Parameters:
    ///   - surface: The face, whose texture minimum and extents give the offsets and limits.
    ///   - textureVectors: The face's `s` and `t` texture axes, each with its offset in `w`.
    ///   - mipLevel: The mip level the face is drawn at, from 0 for the largest to 3 for the smallest.
    ///   - view: The camera axes, which turn the texture axes into camera space.
    ///   - projection: The view's projection, giving the screen centre and the inverse scales.
    ///   - transformedOrigin: The camera's position relative to the entity, in camera axes.
    mutating func calculate(
        surface: BrushSurface, textureVectors: [2 of SIMD4<Float>], mipLevel: Int, view: ViewOrientation,
        projection: ViewProjection, transformedOrigin: SIMD3<Float>
    ) {
        let mipScale = Float(1.0 / Double(Float(1 << mipLevel)))
        let sVector = textureVectors[0]
        let tVector = textureVectors[1]
        let sAxis = view.transform(SIMD3(sVector.x, sVector.y, sVector.z))
        let tAxis = view.transform(SIMD3(tVector.x, tVector.y, tVector.z))
        var scale = projection.xScaleInverse * mipScale
        sOverZStepU = sAxis.x * scale
        tOverZStepU = tAxis.x * scale
        scale = projection.yScaleInverse * mipScale
        sOverZStepV = -sAxis.y * scale
        tOverZStepV = -tAxis.y * scale
        sOverZOrigin = sAxis.z * mipScale - projection.xCenter * sOverZStepU - projection.yCenter * sOverZStepV
        tOverZOrigin = tAxis.z * mipScale - projection.xCenter * tOverZStepU - projection.yCenter * tOverZStepV
        let scaledOrigin = transformedOrigin * mipScale
        let fixedScale = Float(0x10000) * mipScale
        sAdjust = Self.adjust(
            CMath.dot(scaledOrigin, sAxis), minimum: surface.textureMinimum.x, offset: sVector.w * fixedScale,
            mipLevel: mipLevel)
        tAdjust = Self.adjust(
            CMath.dot(scaledOrigin, tAxis), minimum: surface.textureMinimum.y, offset: tVector.w * fixedScale,
            mipLevel: mipLevel)
        sExtent = ((surface.extents.x << 16) >> Int32(mipLevel)) &- 1
        tExtent = ((surface.extents.y << 16) >> Int32(mipLevel)) &- 1
    }

    /// Returns a 16.16 texture offset: `(fixed16_t)(dot * 0x10000 + 0.5) - ((mins << 16) >> mip) + vecs[3]*t`.
    ///
    /// The integer part is converted to float to add the offset, and the float sum truncated back to an
    /// integer, as the C expression does.
    ///
    /// - Parameters:
    ///   - dot: The dot product of the scaled origin with the texture axis.
    ///   - minimum: The face's texture minimum along the axis, in texels of the largest mip level.
    ///   - offset: The axis's offset, in 16.16 fixed point at this mip level.
    ///   - mipLevel: The mip level the face is drawn at.
    /// - Returns: The 16.16 offset, saturated to the range of `Int32`.
    private static func adjust(_ dot: Float, minimum: Int32, offset: Float, mipLevel: Int) -> Int32 {
        let rounded = Int32(saturating: Double(dot * Float(0x10000)) + 0.5)
        let corner = (minimum << 16) >> Int32(mipLevel)
        return Int32(saturating: Float(rounded &- corner) + offset)
    }
}
