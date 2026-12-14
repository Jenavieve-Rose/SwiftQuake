// SPDX-License-Identifier: GPL-2.0-or-later
// Triangle clipping follows id Software's WinQuake r_aclip.c (R_Alias_clip_z, R_Alias_clip_left and its
// siblings, R_AliasClip, R_AliasClipTriangle).
import QuakeAssets
import QuakeFoundation

/// The planes a triangle is clipped against, in the order R_AliasClipTriangle applies them.
///
/// The cases are listed in that order, so `allCases` walks the planes as the clipper does. Each side has a
/// matching flag on a vertex that says it lies beyond the side (see ``flag``).
///
/// ```swift
/// for side in AliasClipSide.allCases where flags.contains(side.flag) { /* clip against `side` */ }
/// ```
enum AliasClipSide: CaseIterable {
    /// The near plane, in front of which a vertex must be to be projected.
    case near

    /// The left edge of the view rectangle.
    case left

    /// The right edge of the view rectangle.
    case right

    /// The bottom edge of the view rectangle.
    case bottom

    /// The top edge of the view rectangle.
    case top

    /// The vertex flag that marks a vertex as lying beyond this side.
    var flag: AliasClipFlags {
        switch self {
        case .near: .near
        case .left: .left
        case .right: .right
        case .bottom: .bottom
        case .top: .top
        }
    }
}

extension SoftwareRenderer {
    /// Clips a triangle against the sides it crosses and draws what is left, as R_AliasClipTriangle does.
    ///
    /// The three vertices are copied, with the skin's seam fixed up for a back-facing triangle. The polygon
    /// is then clipped against each side that any vertex lies beyond, in ``AliasClipSide`` order. The result
    /// is clamped into the view rectangle and drawn as a fan of triangles. A triangle clipped away entirely
    /// draws nothing.
    ///
    /// ```swift
    /// clipAliasTriangle(triangle)
    /// ```
    ///
    /// - Parameter triangle: The triangle, whose vertices are already in `aliasState` with their clip
    ///   flags set.
    func clipAliasTriangle(_ triangle: AliasModel.Triangle) {
        let indices: [3 of Int] = [triangle.vertexIndices.x, triangle.vertexIndices.y, triangle.vertexIndices.z]
        for corner in 0..<3 {
            var vertex = aliasState.finalVertices[indices[corner]]
            if !triangle.facesFront && vertex.flags.contains(.onSeam) {
                vertex.s &+= aliasState.setup.seamAdjust
            }
            aliasState.clipPolygons[0][corner] = vertex
        }
        var flags = aliasState.clipPolygons[0][0].flags.union(aliasState.clipPolygons[0][1].flags)
            .union(aliasState.clipPolygons[0][2].flags)
        var current = 0
        var count = 3
        for side in AliasClipSide.allCases where flags.contains(side.flag) {
            if side == .near {
                for corner in 0..<3 { aliasState.clipViewVertices[corner] = aliasState.viewVertices[indices[corner]] }
            }
            count = clipPolygon(from: current, count: count, side: side)
            if count == 0 { return }
            current ^= 1
            if side == .near {
                flags = aliasState.clipPolygons[1][0].flags.union(aliasState.clipPolygons[1][1].flags)
                    .union(aliasState.clipPolygons[1][2].flags)
            }
        }
        clampToView(polygon: current, count: count)
        let polygon = aliasState.clipPolygons[current]
        for corner in 1..<max(1, count - 1) {
            drawAliasTriangle(polygon[0], polygon[corner], polygon[corner + 1], facesFront: triangle.facesFront)
        }
    }

    /// Clips a polygon against one side, as R_AliasClip does.
    ///
    /// It keeps the vertices inside `side` and adds one where each edge crosses it. The two polygon
    /// buffers in `aliasState` alternate: the input is `input` and the output goes in the other.
    ///
    /// - Parameters:
    ///   - input: The index (0 or 1) of the polygon buffer to read.
    ///   - count: The number of vertices in the input polygon.
    ///   - side: The side to clip against.
    /// - Returns: The number of vertices written to the other buffer; 0 when the polygon is clipped away.
    private func clipPolygon(from input: Int, count: Int, side: AliasClipSide) -> Int {
        let output = input ^ 1
        var previous = count - 1
        var written = 0
        for index in 0..<count {
            let previousOutside = !aliasState.clipPolygons[input][previous].flags.intersection(side.flag).isEmpty
            let outside = !aliasState.clipPolygons[input][index].flags.intersection(side.flag).isEmpty
            defer { previous = index }
            if outside && previousOutside { continue }
            if outside != previousOutside {
                var crossing = intersection(side, input: input, first: previous, second: index)
                crossing.flags = screenClipFlags(crossing)
                aliasState.clipPolygons[output][written] = crossing
                written += 1
            }
            if !outside {
                aliasState.clipPolygons[output][written] = aliasState.clipPolygons[input][index]
                written += 1
            }
        }
        return written
    }

    /// Returns the vertex where an edge of the polygon crosses a side.
    ///
    /// The clip functions interpolate from whichever end is lower on screen (the one with the larger `y`),
    /// so both directions round alike. The near plane is interpolated in camera space and then projected.
    ///
    /// - Parameters:
    ///   - side: The side the edge crosses.
    ///   - input: The index (0 or 1) of the polygon buffer holding the edge.
    ///   - first: The index of the edge's first vertex in that polygon.
    ///   - second: The index of the edge's second vertex in that polygon.
    /// - Returns: The crossing vertex, with its clip flags empty.
    private func intersection(_ side: AliasClipSide, input: Int, first: Int, second: Int) -> FinalVertex {
        let firstVertex = aliasState.clipPolygons[input][first]
        let secondVertex = aliasState.clipPolygons[input][second]
        let firstIsLower = firstVertex.y >= secondVertex.y
        if side == .near {
            let (from, to) = firstIsLower ? (first, second) : (second, first)
            return nearIntersection(input: input, from: from, to: to)
        }
        let (from, to) = firstIsLower ? (firstVertex, secondVertex) : (secondVertex, firstVertex)
        let rect = projection.rect
        let scale: Float
        switch side {
        case .left: scale = Float(Int32(rect.x) &- from.x) / Float(to.x &- from.x)
        case .right: scale = Float(Int32(rect.right) &- from.x) / Float(to.x &- from.x)
        case .top: scale = Float(Int32(rect.y) &- from.y) / Float(to.y &- from.y)
        case .bottom, .near: scale = Float(Int32(rect.bottom) &- from.y) / Float(to.y &- from.y)
        }
        func blend(_ a: Int32, _ b: Int32) -> Int32 {
            Int32(saturating: Double(Float(a) + Float(b &- a) * scale) + 0.5)
        }
        return FinalVertex(
            x: blend(from.x, to.x), y: blend(from.y, to.y), s: blend(from.s, to.s), t: blend(from.t, to.t),
            light: blend(from.light, to.light), depth: blend(from.depth, to.depth), flags: [])
    }

    /// Returns the vertex where an edge crosses the near plane, as R_Alias_clip_z does.
    ///
    /// It interpolates in camera space to the near plane, then projects. The skin coordinates and light are
    /// interpolated by the same fraction.
    ///
    /// - Parameters:
    ///   - input: The index (0 or 1) of the polygon buffer holding the edge.
    ///   - from: The index of the edge's end that is lower on screen.
    ///   - to: The index of the edge's other end.
    /// - Returns: The projected vertex on the near plane, with its clip flags empty.
    private func nearIntersection(input: Int, from: Int, to: Int) -> FinalVertex {
        let start = aliasState.clipViewVertices[from]
        let end = aliasState.clipViewVertices[to]
        let fromVertex = aliasState.clipPolygons[input][from]
        let toVertex = aliasState.clipPolygons[input][to]
        let scale = (Self.aliasNearPlane - start.z) / (end.z - start.z)
        let camera = SIMD3<Float>(
            start.x + (end.x - start.x) * scale, start.y + (end.y - start.y) * scale, Self.aliasNearPlane)
        func blend(_ a: Int32, _ b: Int32) -> Int32 { Int32(saturating: Float(a) + Float(b &- a) * scale) }
        var vertex = FinalVertex()
        vertex.s = blend(fromVertex.s, toVertex.s)
        vertex.t = blend(fromVertex.t, toVertex.t)
        vertex.light = blend(fromVertex.light, toVertex.light)
        project(&vertex, camera: camera, setup: aliasState.setup)
        return vertex
    }

    /// Clamps a clipped polygon's vertices into the view rectangle and clears their flags.
    ///
    /// The fill rule lets vertices sit on the right and bottom edges, so the clamp includes them.
    ///
    /// - Parameters:
    ///   - polygon: The index (0 or 1) of the polygon buffer to change.
    ///   - count: The number of vertices in the polygon.
    private func clampToView(polygon: Int, count: Int) {
        let rect = projection.rect
        for index in 0..<count {
            var vertex = aliasState.clipPolygons[polygon][index]
            if vertex.x < Int32(rect.x) {
                vertex.x = Int32(rect.x)
            } else if vertex.x > Int32(rect.right) {
                vertex.x = Int32(rect.right)
            }
            if vertex.y < Int32(rect.y) {
                vertex.y = Int32(rect.y)
            } else if vertex.y > Int32(rect.bottom) {
                vertex.y = Int32(rect.bottom)
            }
            vertex.flags = []
            aliasState.clipPolygons[polygon][index] = vertex
        }
    }
}
