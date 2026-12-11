// SPDX-License-Identifier: GPL-2.0-or-later
// Sprite rasterizing follows id Software's WinQuake d_sprite.c (D_DrawSprite, D_SpriteCalculateGradients,
// D_SpriteScanLeftEdge, D_SpriteScanRightEdge, D_SpriteDrawSpans): perspective-correct every 8 pixels,
// index 255 transparent, depth tested but not drawn behind nearer pixels.
import Foundation
import QuakeAssets
import QuakeFoundation

/// How texture coordinates and inverse depth vary across the screen for one sprite.
struct SpriteGradients: Sendable {
    var sOverZStepU: Float
    var tOverZStepU: Float
    var sOverZStepV: Float
    var tOverZStepV: Float
    var inverseDepthStepU: Float
    var inverseDepthStepV: Float
    var sOverZOrigin: Float
    var tOverZOrigin: Float
    var inverseDepthOrigin: Float
    var sAdjust: Int32
    var tAdjust: Int32
    var sExtent: Int32
    var tExtent: Int32

    /// D_SpriteCalculateGradients.
    init(description: SpriteDescription, view: ViewOrientation, projection: ViewProjection, image: IndexedImage) {
        let normal = view.transform(description.forward)
        let sAxis = view.transform(description.right)
        let tAxis = -view.transform(description.up)
        let distanceInverse = Float(1.0 / Double(-CMath.dot(description.modelOrigin, description.forward)))
        sOverZStepU = sAxis.x * projection.xScaleInverse
        tOverZStepU = tAxis.x * projection.xScaleInverse
        sOverZStepV = -sAxis.y * projection.yScaleInverse
        tOverZStepV = -tAxis.y * projection.yScaleInverse
        inverseDepthStepU = normal.x * projection.xScaleInverse * distanceInverse
        inverseDepthStepV = -normal.y * projection.yScaleInverse * distanceInverse
        sOverZOrigin = sAxis.z - projection.xCenter * sOverZStepU - projection.yCenter * sOverZStepV
        tOverZOrigin = tAxis.z - projection.xCenter * tOverZStepU - projection.yCenter * tOverZStepV
        inverseDepthOrigin =
            normal.z * distanceInverse - projection.xCenter * inverseDepthStepU - projection.yCenter
            * inverseDepthStepV
        let local = view.transform(description.modelOrigin)
        let width = Int32(image.width)
        let height = Int32(image.height)
        sAdjust = Int32(saturating: Double(CMath.dot(local, sAxis) * 65536) + 0.5) &- ((-(width >> 1)) &<< 16)
        tAdjust = Int32(saturating: Double(CMath.dot(local, tAxis) * 65536) + 0.5) &- ((-(height >> 1)) &<< 16)
        sExtent = (width &<< 16) &- 1
        tExtent = (height &<< 16) &- 1
    }
}

/// One screen row of a sprite (`sspan_t`).
struct SpriteSpan: Sendable {
    var u: Int32 = 0
    var v: Int32 = 0
    var count: Int32 = 0
}

/// The span list D_DrawSprite fills, kept between sprites as the C stack array effectively is.
struct SpriteRasterizer {
    /// `DS_SPAN_LIST_END`.
    static let listEnd: Int32 = -128
    var spans = [SpriteSpan](repeating: SpriteSpan(), count: ScreenGeometry.maximumHeight + 2)

    /// D_DrawSprite: find the top and bottom corners, scan both edges into spans, then draw them.
    mutating func draw<Target: SpriteDrawTarget>(
        image: IndexedImage, points: [21 of SpriteScreenPoint], count: Int, gradients: SpriteGradients,
        projection: ViewProjection, into framebuffer: inout Target
    ) {
        var top: Float = 999_999.9
        var bottom: Float = -999_999.9
        var topIndex = 0
        var bottomIndex = 0
        for index in 0..<count {
            if points[index].v < top {
                top = points[index].v
                topIndex = index
            }
            if points[index].v > bottom {
                bottom = points[index].v
                bottomIndex = index
            }
        }
        guard Float(ceil(Double(top))) < Float(ceil(Double(bottom))) else { return }
        scanLeftEdge(points, count: count, top: topIndex, bottom: bottomIndex)
        scanRightEdge(points, count: count, top: topIndex, bottom: bottomIndex, projection: projection)
        drawSpans(image: image, gradients: gradients, into: &framebuffer)
    }

    // D_SpriteScanLeftEdge: walks backwards from the top corner, recording where each row starts.
    private mutating func scanLeftEdge(_ points: [21 of SpriteScreenPoint], count: Int, top: Int, bottom: Int) {
        var written = 0
        var index = top == 0 ? count : top
        let last = bottom == 0 ? count : bottom
        var rowTop = Float(ceil(Double(points[index].v)))
        repeat {
            let vertex = points[index]
            let next = points[index - 1]
            let rowBottom = Float(ceil(Double(next.v)))
            if rowTop < rowBottom {
                let slope = (next.u - vertex.u) / (next.v - vertex.v)
                let step = Int32(saturating: slope * 65536)
                var u = Int32(saturating: (vertex.u + slope * (rowTop - vertex.v)) * 65536) &+ 0xFFFF
                for row in Int32(saturating: rowTop)..<max(Int32(saturating: rowTop), Int32(saturating: rowBottom))
                where written < spans.count {
                    spans[written].u = u >> 16
                    spans[written].v = row
                    u &+= step
                    written += 1
                }
            }
            rowTop = rowBottom
            index -= 1
            if index == 0 { index = count }
        } while index != last
    }

    // D_SpriteScanRightEdge: walks forwards from the top corner, clamped to the view, setting each row's length.
    private mutating func scanRightEdge(
        _ points: [21 of SpriteScreenPoint], count: Int, top: Int, bottom: Int, projection: ViewProjection
    ) {
        var written = 0
        var index = top
        var vertexV = points[index].v.clamped(low: projection.topLimit, high: projection.bottomLimit)
        var rowTop = Float(ceil(Double(vertexV)))
        repeat {
            let nextV = points[index + 1].v.clamped(low: projection.topLimit, high: projection.bottomLimit)
            let rowBottom = Float(ceil(Double(nextV)))
            if rowTop < rowBottom {
                let vertexU = points[index].u.clamped(low: projection.leftLimit, high: projection.rightLimit)
                let nextU = points[index + 1].u.clamped(low: projection.leftLimit, high: projection.rightLimit)
                let slope = (nextU - vertexU) / (nextV - vertexV)
                let step = Int32(saturating: slope * 65536)
                var u = Int32(saturating: (vertexU + slope * (rowTop - vertexV)) * 65536) &+ 0xFFFF
                for _ in Int32(saturating: rowTop)..<max(Int32(saturating: rowTop), Int32(saturating: rowBottom))
                where written < spans.count {
                    spans[written].count = (u >> 16) &- spans[written].u
                    u &+= step
                    written += 1
                }
            }
            rowTop = rowBottom
            vertexV = nextV
            index += 1
            if index == count { index = 0 }
        } while index != bottom
        if written < spans.count { spans[written].count = Self.listEnd }
    }
}
