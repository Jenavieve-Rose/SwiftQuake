// SPDX-License-Identifier: GPL-2.0-or-later
// Sprite rasterizing follows id Software's WinQuake d_sprite.c (D_DrawSprite, D_SpriteCalculateGradients,
// D_SpriteScanLeftEdge, D_SpriteScanRightEdge, D_SpriteDrawSpans): perspective-correct every 8 pixels,
// index 255 transparent, depth tested but not drawn behind nearer pixels.
import Foundation
import QuakeAssets
import QuakeFoundation

/// How texture coordinates and inverse depth vary across the screen for one sprite.
///
/// A sprite is a flat poster, so its texture coordinates divided by depth (`s/z`, `t/z`) and its inverse
/// depth (`1/z`) each change linearly across the screen: a value at screen position `(u, v)` is
/// `origin + u * stepU + v * stepV`. The span loop evaluates those three planes, divides to get the true
/// texture position, and steps between divisions. The values follow WinQuake's `d_sdivzstepu`,
/// `d_sdivzorigin`, `d_zistepu`, `d_ziorigin`, `sadjust` and their relatives (`d_sprite.c`).
///
/// ```swift
/// let gradients = SpriteGradients(
///     description: description, view: view, projection: projection, image: frame.image)
/// ```
struct SpriteGradients: Sendable {
    /// How much `s/z` changes per screen pixel across.
    var sOverZStepU: Float

    /// How much `t/z` changes per screen pixel across.
    var tOverZStepU: Float

    /// How much `s/z` changes per screen pixel down.
    var sOverZStepV: Float

    /// How much `t/z` changes per screen pixel down.
    var tOverZStepV: Float

    /// How much `1/z` changes per screen pixel across.
    var inverseDepthStepU: Float

    /// How much `1/z` changes per screen pixel down.
    var inverseDepthStepV: Float

    /// The value of `s/z` at screen position (0, 0).
    var sOverZOrigin: Float

    /// The value of `t/z` at screen position (0, 0).
    var tOverZOrigin: Float

    /// The value of `1/z` at screen position (0, 0).
    var inverseDepthOrigin: Float

    /// The 16.16 fixed-point amount added to `s` to move the sprite's centre to the middle of the image.
    var sAdjust: Int32

    /// The 16.16 fixed-point amount added to `t` to move the sprite's centre to the middle of the image.
    var tAdjust: Int32

    /// The largest `s` the image allows, in 16.16 fixed point: its width less the smallest fraction.
    var sExtent: Int32

    /// The largest `t` the image allows, in 16.16 fixed point: its height less the smallest fraction.
    var tExtent: Int32

    /// Creates the gradients for one sprite as seen from the camera, following `D_SpriteCalculateGradients`.
    ///
    /// - Parameters:
    ///   - description: The sprite's axes and the origin of its model.
    ///   - view: The camera's orientation, which takes the sprite's axes into view space.
    ///   - projection: The view's projection: its centre and the inverse of its scale.
    ///   - image: The sprite frame, whose size sets the centring and the extents.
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
///
/// The left edge scan fills in `u` and `v`; the right edge scan then sets `count`.
struct SpriteSpan: Sendable {
    /// The column of the span's first pixel.
    var u: Int32 = 0

    /// The row the span lies on.
    var v: Int32 = 0

    /// The number of pixels in the span, or ``SpriteRasterizer/listEnd`` on the entry that ends the list.
    var count: Int32 = 0
}

/// The span list that `D_DrawSprite` fills, kept between sprites as the C stack array effectively is.
///
/// A sprite is a convex polygon of at most 20 projected corners. The rasterizer finds its top and bottom
/// corners, walks each side to get one span for every row it covers, then draws the spans through a
/// ``SpriteDrawTarget``. The renderer keeps one rasterizer so that the span array is allocated once.
///
/// ```swift
/// var rasterizer = SpriteRasterizer()
/// rasterizer.draw(
///     image: image, points: points, count: count, gradients: gradients, projection: projection,
///     into: &framebuffer)
/// ```
struct SpriteRasterizer {
    /// The count that marks the end of the span list (`DS_SPAN_LIST_END` in `d_local.h`).
    static let listEnd: Int32 = -128

    /// The spans of the sprite being drawn, one for each row, ended by an entry whose count is ``listEnd``.
    var spans = [SpriteSpan](repeating: SpriteSpan(), count: ScreenGeometry.maximumHeight + 2)

    /// Draws a sprite: finds the top and bottom corners, scans both edges into spans, then draws them.
    ///
    /// Follows WinQuake's `D_DrawSprite` (`d_sprite.c`). Nothing is drawn when the top and bottom corners
    /// round up to the same row.
    ///
    /// ```swift
    /// spriteRasterizer.draw(
    ///     image: image, points: clip.points, count: clip.count, gradients: gradients,
    ///     projection: projection, into: &target)
    /// ```
    ///
    /// - Parameters:
    ///   - image: The sprite frame to sample.
    ///   - points: The projected corners of the clipped sprite, in screen pixels. The scans read one past
    ///     `count - 1`, so the caller repeats the first corner after the last, as WinQuake does.
    ///   - count: The number of corners in `points`.
    ///   - gradients: How the sprite's texture coordinates and depth vary across the screen.
    ///   - projection: The view's projection, whose limits clamp the right edge to the view.
    ///   - framebuffer: Where the spans are drawn.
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

    /// Records where each row of the sprite starts, walking backwards from the top corner.
    ///
    /// Follows WinQuake's `D_SpriteScanLeftEdge` (`d_sprite.c`). It sets `u` and `v` of each span in
    /// ``spans``; ``scanRightEdge(_:count:top:bottom:projection:)`` sets the lengths afterwards.
    ///
    /// - Parameters:
    ///   - points: The projected corners, with the first repeated at index `count`.
    ///   - count: The number of distinct corners.
    ///   - top: The index of the corner with the smallest row.
    ///   - bottom: The index of the corner with the largest row.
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

    /// Sets each row's length, walking forwards from the top corner with the edge clamped to the view.
    ///
    /// Follows WinQuake's `D_SpriteScanRightEdge` (`d_sprite.c`). It subtracts each row's start (found by
    /// ``scanLeftEdge(_:count:top:bottom:)``) from where the right edge falls, then ends the list by giving
    /// the entry after the last row a count of ``listEnd``.
    ///
    /// - Parameters:
    ///   - points: The projected corners, with the first repeated at index `count`.
    ///   - count: The number of distinct corners.
    ///   - top: The index of the corner with the smallest row.
    ///   - bottom: The index of the corner with the largest row.
    ///   - projection: The view's projection, whose limits clamp the edge.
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
