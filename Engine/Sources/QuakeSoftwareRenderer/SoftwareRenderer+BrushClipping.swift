// SPDX-License-Identifier: GPL-2.0-or-later
// Splitting brush-entity faces along world planes follows id Software's WinQuake r_bsp.c
// (R_DrawSolidClippedSubmodelPolygons, R_RecursiveClipBPoly; bedge_t in r_local.h).
import QuakeAssets
import QuakeClient
import QuakeFoundation

/// An edge of a brush-entity face being split into world leaves (`bedge_t`).
struct BrushEdge: Sendable {
    var start = SIMD3<Float>.zero
    var end = SIMD3<Float>.zero
    var next: Int?
}

/// The edge pool R_RecursiveClipBPoly fills, and the crossing points it remembers between calls.
struct BrushClipState: Sendable {
    var edges: [BrushEdge]
    var edgeCount = 0
    var vertexCount = 0
    /// Where the outline last entered and left the front side; kept between calls as WinQuake's statics are.
    var frontEnter = SIMD3<Float>.zero
    var frontExit = SIMD3<Float>.zero

    init(edgeCapacity: Int = ScanLimits.brushEdgeCapacity) {
        edges = Array(repeating: BrushEdge(), count: edgeCapacity)
    }
}

extension SoftwareRenderer {
    private func refuseBrushPiece() -> [2 of Int?]? {
        scan.poolRefusalCount += 1
        return nil
    }

    /// Under the extended profile the brush-clipping pools double before they would refuse a crossing.
    private func growBrushPools() {
        guard capacity.grows else { return }
        if brushClip.vertexCount + 1 >= capacity.brushVertices { capacity.brushVertices *= 2 }
        if brushClip.edgeCount + 3 >= capacity.brushEdges {
            brushClip.edges += Array(repeating: BrushEdge(), count: capacity.brushEdges)
            capacity.brushEdges *= 2
        }
    }

    /// R_DrawSolidClippedSubmodelPolygons: each face toward the camera is cut along the world's planes
    /// below `topNode`, and each piece is drawn with the key of the leaf it lands in.
    func drawClippedSubmodelFaces(_ model: BrushEntityModel, pose: EntityPose, topNode: BSPChild, clipFlags: UInt8) {
        guard let tables = world?.brushes[model.brush].tables, case .node(let top) = topNode else { return }
        let map = model.map
        for face in model.faces {
            let surface = tables.surfaces[face]
            guard facesCamera(surface, map: map), !surface.surfaceEdgeRange.isEmpty else { continue }
            brushClip.vertexCount = 0
            brushClip.edgeCount = surface.surfaceEdgeRange.count
            while capacity.grows && brushClip.edgeCount + 3 >= capacity.brushEdges { growBrushPools() }
            for (position, surfaceEdge) in surface.surfaceEdgeRange.enumerated() {
                let signed = map.surfaceEdges[surfaceEdge]
                let vertices = map.edges[abs(signed)]
                let (first, second) = signed > 0 ? (vertices.x, vertices.y) : (vertices.y, vertices.x)
                let isLast = position == surface.surfaceEdgeRange.count - 1
                brushClip.edges[position] = BrushEdge(
                    start: map.vertices[first], end: map.vertices[second], next: isLast ? nil : position + 1)
            }
            clipBrushPolygon(
                firstEdge: 0, node: top, face: FaceReference(brush: model.brush, surface: face), origin: pose.origin,
                clipFlags: clipFlags)
        }
    }

    /// R_RecursiveClipBPoly: splits the edge list by a world node's plane (moved into the entity's frame)
    /// and recurses into each visible side, drawing the pieces that reach non-solid leaves.
    private func clipBrushPolygon(
        firstEdge: Int, node nodeIndex: Int, face: FaceReference, origin: SIMD3<Float>,
        clipFlags: UInt8
    ) {
        guard let map = world?.map else { return }
        let node = map.nodes[nodeIndex]
        let split = map.planes[node.planeIndex]
        let planeDistance = split.distance - CMath.dot(origin, split.normal)
        let planeNormal = SIMD3(
            CMath.dot(view.entityRotation[0], split.normal), CMath.dot(view.entityRotation[1], split.normal),
            CMath.dot(view.entityRotation[2], split.normal))
        guard let sides = splitBrushEdges(firstEdge: firstEdge, normal: planeNormal, distance: planeDistance) else {
            return
        }
        for side in 0..<2 {
            guard let edges = sides[side] else { continue }
            switch node.child(onBackSide: side == 1) {
            case .leaf(let leaf):
                guard world?.leafVisibleFrame[leaf] == visibleFrameCount, map.leaves[leaf].contents != .solid else {
                    continue
                }
                currentBrushKey = world?.leafKey[leaf] ?? 0
                renderBrushModelFace(face, firstEdge: edges, clipFlags: clipFlags)
            case .node(let child):
                guard world?.nodeVisibleFrame[child] == visibleFrameCount else { continue }
                clipBrushPolygon(firstEdge: edges, node: child, face: face, origin: origin, clipFlags: clipFlags)
            }
        }
    }

    // Sorts the edges to the front (0) and back (1) of the plane, cutting those that cross it and closing
    // each side along the cut. Nil when the clip buffers are full, which drops the polygon as C does.
    private func splitBrushEdges(firstEdge: Int, normal: SIMD3<Float>, distance planeDistance: Float) -> [2 of Int?]? {
        var sides: [2 of Int?] = [nil, nil]
        var makesClippedEdge = false
        var current: Int? = firstEdge
        while let index = current {
            let edge = brushClip.edges[index]
            current = edge.next
            let lastDistance = CMath.dot(edge.start, normal) - planeDistance
            let lastSide = lastDistance > 0 ? 0 : 1
            let distance = CMath.dot(edge.end, normal) - planeDistance
            let side = distance > 0 ? 0 : 1
            guard side != lastSide else {
                brushClip.edges[index].next = sides[side]
                sides[side] = index
                continue
            }
            growBrushPools()
            guard brushClip.vertexCount < capacity.brushVertices else { return refuseBrushPiece() }
            let fraction = lastDistance / (lastDistance - distance)
            let crossing = SIMD3(
                edge.start.x + fraction * (edge.end.x - edge.start.x),
                edge.start.y + fraction * (edge.end.y - edge.start.y),
                edge.start.z + fraction * (edge.end.z - edge.start.z))
            brushClip.vertexCount += 1
            guard brushClip.edgeCount < capacity.brushEdges - 1 else { return refuseBrushPiece() }
            appendBrushEdge(edge.start, crossing, to: &sides[lastSide])
            appendBrushEdge(crossing, edge.end, to: &sides[side])
            if side == 0 { brushClip.frontEnter = crossing } else { brushClip.frontExit = crossing }
            makesClippedEdge = true
        }
        if makesClippedEdge {
            growBrushPools()
            guard brushClip.edgeCount < capacity.brushEdges - 2 else { return refuseBrushPiece() }
            appendBrushEdge(brushClip.frontExit, brushClip.frontEnter, to: &sides[0])
            appendBrushEdge(brushClip.frontEnter, brushClip.frontExit, to: &sides[1])
        }
        return sides
    }

    private func appendBrushEdge(_ start: SIMD3<Float>, _ end: SIMD3<Float>, to list: inout Int?) {
        let index = brushClip.edgeCount
        brushClip.edges[index] = BrushEdge(start: start, end: end, next: list)
        list = index
        brushClip.edgeCount += 1
    }
}
