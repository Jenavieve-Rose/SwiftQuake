// SPDX-License-Identifier: GPL-2.0-or-later
// Triangle clipping follows id Software's WinQuake r_aclip.c (R_Alias_clip_z, R_Alias_clip_left and its
// siblings, R_AliasClip, R_AliasClipTriangle).
import QuakeAssets
import QuakeFoundation

/// The planes a triangle is clipped against, in the order R_AliasClipTriangle applies them.
enum AliasClipSide: CaseIterable {
    case near, left, right, bottom, top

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
    /// R_AliasClipTriangle: copy with seam fix-up, clip against each crossed plane, clamp, then draw as a fan.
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

    // R_AliasClip: keeps vertices inside `side` and adds one where each edge crosses it.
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

    // The clip functions interpolate from whichever end is lower on screen, so both directions round alike.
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

    // R_Alias_clip_z: interpolate in camera space to the near plane, then project.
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

    // The fill rule lets vertices sit on the right and bottom edges, so clamp into the rectangle inclusively.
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
