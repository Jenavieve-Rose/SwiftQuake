// SPDX-License-Identifier: GPL-2.0-or-later
// Texture gradients across the screen follow id Software's WinQuake d_edge.c (D_CalcGradients) and the
// d_local.h globals (d_sdivzstepu, sadjust, bbextents…).
import QuakeAssets
import QuakeFoundation

/// How texture coordinates over depth, and inverse depth, change across the screen for one surface.
struct SpanGradients: Sendable {
    var sOverZStepU: Float = 0
    var tOverZStepU: Float = 0
    var sOverZStepV: Float = 0
    var tOverZStepV: Float = 0
    var sOverZOrigin: Float = 0
    var tOverZOrigin: Float = 0
    var inverseDepthStepU: Float = 0
    var inverseDepthStepV: Float = 0
    var inverseDepthOrigin: Float = 0
    /// 16.16 offsets that move texture coordinates to the cached surface's corner (`sadjust`, `tadjust`).
    var sAdjust: Int32 = 0
    var tAdjust: Int32 = 0
    /// The largest 16.16 coordinates inside the cached surface (`bbextents`, `bbextentt`).
    var sExtent: Int32 = 0
    var tExtent: Int32 = 0

    /// The inverse-depth plane of a scanned surface.
    init(surface: ScanSurface) {
        inverseDepthStepU = surface.inverseDepthStepU
        inverseDepthStepV = surface.inverseDepthStepV
        inverseDepthOrigin = surface.inverseDepthOrigin
    }

    /// D_CalcGradients: the texture planes of a face at a mip level, seen from `transformedOrigin` (the camera
    /// relative to the entity, in camera axes).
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

    // `(fixed16_t)(dot * 0x10000 + 0.5) - ((mins << 16) >> mip) + vecs[3]*t`: the integer part is converted to
    // float to add the offset, and the float sum truncated back to int.
    private static func adjust(_ dot: Float, minimum: Int32, offset: Float, mipLevel: Int) -> Int32 {
        let rounded = Int32(saturating: Double(dot * Float(0x10000)) + 0.5)
        let corner = (minimum << 16) >> Int32(mipLevel)
        return Int32(saturating: Float(rounded &- corner) + offset)
    }
}
