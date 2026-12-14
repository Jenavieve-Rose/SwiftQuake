// SPDX-License-Identifier: GPL-2.0-or-later
// Distant models are drawn point by point, following id Software's WinQuake d_polyse.c
// (D_PolysetDrawFinalVerts, D_DrawSubdiv, D_PolysetRecursiveTriangle).

extension AliasRasterizer {
    /// Draws every vertex of a model as one pixel, leaving out those on or past the view's right and bottom.
    ///
    /// This follows WinQuake's `D_PolysetDrawFinalVerts` (`d_polyse.c`). Each pixel is shaded
    /// through the colormap row of its vertex's light and depth tested by the target.
    ///
    /// ```swift
    /// rasterizer.drawPoints(vertices, setup: setup, view: view, into: &framebuffer)
    /// ```
    ///
    /// - Parameters:
    ///   - vertices: The model's vertices, already placed on the screen.
    ///   - setup: The skin and shading values of the model the vertices belong to.
    ///   - view: The rectangle of the 3D view, in screen pixels.
    ///   - framebuffer: The target that receives each point.
    func drawPoints<Target: AliasDrawTarget>(
        _ vertices: ArraySlice<FinalVertex>, setup: AliasDrawSetup, view: PixelRect, into framebuffer: inout Target
    ) {
        for vertex in vertices where vertex.x < Int32(view.right) && vertex.y < Int32(view.bottom) {
            Self.plot(vertex, colormapRow: Int(vertex.light & 0xFF00), setup: setup, into: &framebuffer)
        }
    }

    /// Draws one triangle by splitting it until each piece is a pixel, unless it faces away from the camera.
    ///
    /// This follows WinQuake's `D_DrawSubdiv` (`d_polyse.c`). A triangle whose corners wind the wrong way
    /// is culled, the skin's seam is fixed for back-facing triangles, and the triangle is then subdivided
    /// by `D_PolysetRecursiveTriangle`'s rule. Every point it plots takes its colormap row from the first
    /// corner's light, so the triangle is shaded flat.
    ///
    /// ```swift
    /// rasterizer.drawSubdivided(
    ///     corners[0], corners[1], corners[2], facesFront: true, setup: setup, into: &framebuffer)
    /// ```
    ///
    /// - Parameters:
    ///   - first: The triangle's first corner.
    ///   - second: The triangle's second corner.
    ///   - third: The triangle's third corner.
    ///   - facesFront: Whether the triangle faces the front of the model. A back-facing triangle moves each
    ///     seam corner's `s` by ``AliasDrawSetup/seamAdjust``.
    ///   - setup: The skin and shading values of the model the triangle belongs to.
    ///   - framebuffer: The target that receives each point.
    func drawSubdivided<Target: AliasDrawTarget>(
        _ first: FinalVertex, _ second: FinalVertex, _ third: FinalVertex, facesFront: Bool, setup: AliasDrawSetup,
        into framebuffer: inout Target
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

    /// Splits the triangle's first long edge, plots the midpoint and recurses, until every edge is short.
    ///
    /// This follows WinQuake's `D_PolysetRecursiveTriangle` (`d_polyse.c`). The two halves of the split are
    /// subdivided in turn. The midpoint is left unplotted when its edge is a trailing one (it runs down, or
    /// along a row towards the left), so the triangle that shares the edge plots it instead.
    ///
    /// - Parameters:
    ///   - first: The triangle's first corner.
    ///   - second: The triangle's second corner.
    ///   - third: The triangle's third corner.
    ///   - colormapRow: The offset of the colormap row that shades every point: the row times 256.
    ///   - setup: The skin and shading values of the model the triangle belongs to.
    ///   - framebuffer: The target that receives each point.
    private static func subdivide<Target: AliasDrawTarget>(
        _ first: FinalVertex, _ second: FinalVertex, _ third: FinalVertex, colormapRow: Int, setup: AliasDrawSetup,
        into framebuffer: inout Target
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

    /// Returns `true` if an edge spans more than one pixel across or down; otherwise, `false`.
    ///
    /// - Parameters:
    ///   - from: The edge's first end.
    ///   - to: The edge's second end.
    /// - Returns: Whether the edge is too long to stop splitting.
    @inline(__always)
    private static func isLong(_ from: FinalVertex, _ to: FinalVertex) -> Bool {
        let x = to.x &- from.x
        let y = to.y &- from.y
        return x < -1 || x > 1 || y < -1 || y > 1
    }

    /// Draws one vertex as a depth-tested pixel, shaded through a colormap row, if it lies on the screen.
    ///
    /// A vertex with a negative column or row, or an offset past the target's last pixel, is skipped.
    ///
    /// - Parameters:
    ///   - vertex: The point to plot, with its skin position in 16.16 fixed point and its depth.
    ///   - colormapRow: The offset of the colormap row that shades the texel: the row times 256.
    ///   - setup: The skin and shading values of the model the point belongs to.
    ///   - framebuffer: The target that receives the point.
    @inline(__always)
    private static func plot<Target: AliasDrawTarget>(
        _ vertex: FinalVertex, colormapRow: Int, setup: AliasDrawSetup, into framebuffer: inout Target
    ) {
        let offset = Int(vertex.y) * framebuffer.rowWidth + Int(vertex.x)
        guard vertex.x >= 0, vertex.y >= 0, offset < framebuffer.pixelCount else { return }
        let texel = Int(vertex.t >> 16) * Int(setup.skinWidth) + Int(vertex.s >> 16)
        framebuffer.drawAliasPixel(
            at: offset, depth: vertex.depth >> 16, texel: texel, colormapRow: colormapRow, setup: setup)
    }
}
