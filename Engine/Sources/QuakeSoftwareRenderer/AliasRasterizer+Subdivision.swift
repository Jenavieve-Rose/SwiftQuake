// SPDX-License-Identifier: GPL-2.0-or-later
// Distant models are drawn point by point, following id Software's WinQuake d_polyse.c
// (D_PolysetDrawFinalVerts, D_DrawSubdiv, D_PolysetRecursiveTriangle).

extension AliasRasterizer {
    /// D_PolysetDrawFinalVerts: every vertex as one pixel; the right and bottom edges are left out.
    func drawPoints(
        _ vertices: ArraySlice<FinalVertex>, setup: AliasDrawSetup, view: PixelRect,
        into framebuffer: inout IndexedFramebuffer
    ) {
        for vertex in vertices where vertex.x < Int32(view.right) && vertex.y < Int32(view.bottom) {
            Self.plot(vertex, colormapRow: Int(vertex.light & 0xFF00), setup: setup, into: &framebuffer)
        }
    }

    /// D_DrawSubdiv for one triangle: cull by winding, fix the seam, then subdivide down to pixels.
    func drawSubdivided(
        _ first: FinalVertex, _ second: FinalVertex, _ third: FinalVertex, facesFront: Bool, setup: AliasDrawSetup,
        into framebuffer: inout IndexedFramebuffer
    ) {
        let downward: Int32 = (first.y &- second.y) &* (first.x &- third.x)
        let across: Int32 = (first.x &- second.x) &* (first.y &- third.y)
        guard downward &- across < 0 else { return }
        var corners: [3 of FinalVertex] = [first, second, third]
        if !facesFront {
            for index in 0..<3 where corners[index].flags.contains(.onSeam) {
                corners[index].s &+= setup.seamAdjust
            }
        }
        Self.subdivide(
            corners[0], corners[1], corners[2], colormapRow: Int(first.light & 0xFF00), setup: setup,
            into: &framebuffer)
    }

    // D_PolysetRecursiveTriangle: split the first long edge found and draw its midpoint, until every edge
    // spans at most one pixel. Midpoints on trailing edges are left for the neighbouring triangle.
    private static func subdivide(
        _ first: FinalVertex, _ second: FinalVertex, _ third: FinalVertex, colormapRow: Int, setup: AliasDrawSetup,
        into framebuffer: inout IndexedFramebuffer
    ) {
        let (start, end, opposite): (FinalVertex, FinalVertex, FinalVertex)
        if isLong(first, second) {
            (start, end, opposite) = (first, second, third)
        } else if isLong(second, third) {
            (start, end, opposite) = (second, third, first)
        } else if isLong(third, first) {
            (start, end, opposite) = (third, first, second)
        } else {
            return
        }
        var middle = FinalVertex()
        middle.x = (start.x &+ end.x) >> 1
        middle.y = (start.y &+ end.y) >> 1
        middle.s = (start.s &+ end.s) >> 1
        middle.t = (start.t &+ end.t) >> 1
        middle.depth = (start.depth &+ end.depth) >> 1
        let isTrailing = end.y > start.y || (end.y == start.y && end.x < start.x)
        if !isTrailing { plot(middle, colormapRow: colormapRow, setup: setup, into: &framebuffer) }
        subdivide(opposite, start, middle, colormapRow: colormapRow, setup: setup, into: &framebuffer)
        subdivide(opposite, middle, end, colormapRow: colormapRow, setup: setup, into: &framebuffer)
    }

    @inline(__always)
    private static func isLong(_ from: FinalVertex, _ to: FinalVertex) -> Bool {
        let x = to.x &- from.x
        let y = to.y &- from.y
        return x < -1 || x > 1 || y < -1 || y > 1
    }

    // One depth-tested pixel, shaded through the colormap row chosen for the triangle or vertex.
    @inline(__always)
    private static func plot(
        _ vertex: FinalVertex, colormapRow: Int, setup: AliasDrawSetup, into framebuffer: inout IndexedFramebuffer
    ) {
        let offset = Int(vertex.y) * framebuffer.width + Int(vertex.x)
        guard vertex.x >= 0, vertex.y >= 0, offset < framebuffer.pixels.count else { return }
        let depth = vertex.depth >> 16
        guard depth >= Int32(framebuffer.depth[offset]) else { return }
        framebuffer.depth[offset] = Int16(truncatingIfNeeded: depth)
        let texel = Int(vertex.t >> 16) * Int(setup.skinWidth) + Int(vertex.s >> 16)
        let source = texel >= 0 && texel < setup.skin.count ? Int(setup.skin[texel]) : 0
        framebuffer.pixels[offset] = setup.colormap[source + colormapRow]
    }
}
