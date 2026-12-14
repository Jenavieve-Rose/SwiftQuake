// SPDX-License-Identifier: GPL-2.0-or-later
// Splitting brush-entity faces along world planes follows id Software's WinQuake r_bsp.c
// (R_DrawSolidClippedSubmodelPolygons, R_RecursiveClipBPoly; bedge_t in r_local.h).
import QuakeAssets
import QuakeClient
import QuakeFoundation

/// An edge of a brush-entity face being split into world leaves (`bedge_t`).
///
/// A face's outline is a singly linked list of these edges, chained through ``next`` by index into
/// ``BrushClipState/edges``. Splitting the outline along a world plane makes two new lists, each built from
/// whole edges and from the halves of edges that cross the plane.
///
/// ```swift
/// brushClip.edges[position] = BrushEdge(start: map.vertices[first], end: map.vertices[second], next: position + 1)
/// ```
struct BrushEdge: Sendable {
    /// The edge's first end, in world units, in the brush entity's own space.
    var start = SIMD3<Float>.zero

    /// The edge's second end, in the same space as ``start``.
    var end = SIMD3<Float>.zero

    /// The index in ``BrushClipState/edges`` of the next edge of the outline, or `nil` at the end of the list.
    var next: Int?
}

/// The edge pool `R_RecursiveClipBPoly` fills, and the crossing points it remembers between calls.
///
/// The renderer keeps one of these and starts it afresh for each face of each brush entity that is cut along
/// the world's planes. Every cut adds edges to ``edges`` and never removes any, so ``edgeCount`` and
/// ``vertexCount`` rise until the face is done; when either reaches its limit in ``ScanLimits`` the polygon is
/// dropped, as WinQuake drops it.
///
/// ```swift
/// brushClip.vertexCount = 0
/// brushClip.edgeCount = surface.surfaceEdgeRange.count
/// ```
struct BrushClipState: Sendable {
    /// The pool of edges: the face's own outline first, then the pieces made by each cut.
    var edges = [BrushEdge](repeating: BrushEdge(), count: ScanLimits.brushEdgeCapacity)

    /// The number of edges in use in ``edges``, and so the index of the next free one.
    var edgeCount = 0

    /// The number of crossing points made since the face began.
    var vertexCount = 0

    /// Where the outline last entered the front side of a plane.
    ///
    /// It is kept between cuts, as WinQuake's statics are, because the closing edge of a cut joins it to
    /// ``frontExit``.
    var frontEnter = SIMD3<Float>.zero

    /// Where the outline last left the front side of a plane; see ``frontEnter``.
    var frontExit = SIMD3<Float>.zero
}

extension SoftwareRenderer {
    /// Cuts each camera-facing face of a brush entity along the world's planes and draws the pieces.
    ///
    /// This is WinQuake's `R_DrawSolidClippedSubmodelPolygons`. Each face's outline is cut by every plane of
    /// the world nodes below `topNode`, and each piece that lands in a visible, non-solid leaf is drawn with
    /// that leaf's key, so the world's own surfaces sort correctly against it.
    ///
    /// ```swift
    /// case .node:
    ///     drawClippedSubmodelFaces(model, pose: pose, topNode: top, clipFlags: clipFlags)
    /// ```
    ///
    /// - Parameters:
    ///   - model: The brush entity's model, with the range of faces to draw.
    ///   - pose: The entity's pose; its `origin` moves the world's planes into the entity's frame.
    ///   - topNode: The first world node the entity's bounding box straddles. Anything but a node draws
    ///     nothing.
    ///   - clipFlags: The frustum planes the entity straddles, one bit per plane, as
    ///     ``SoftwareRenderer/brushClipFlags(pose:radius:bounds:)`` finds them.
    func drawClippedSubmodelFaces(_ model: BrushEntityModel, pose: EntityPose, topNode: BSPChild, clipFlags: UInt8) {
        guard let tables = world?.brushes[model.brush].tables, case .node(let top) = topNode else { return }
        let map = model.map
        for face in model.faces {
            let surface = tables.surfaces[face]
            guard facesCamera(surface, map: map), !surface.surfaceEdgeRange.isEmpty else { continue }
            brushClip.vertexCount = 0
            brushClip.edgeCount = surface.surfaceEdgeRange.count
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

    /// Splits an outline by a world node's plane and recurses into each visible side.
    ///
    /// This is WinQuake's `R_RecursiveClipBPoly`. The node's plane is moved into the entity's frame, then
    /// ``splitBrushEdges(firstEdge:normal:distance:)`` sorts the outline into a front and a back list. Each
    /// list goes down the matching child: a node is cut again, and a visible non-solid leaf draws the piece
    /// with that leaf's key. A polygon is dropped when the clip buffers fill.
    ///
    /// - Parameters:
    ///   - firstEdge: The index in ``BrushClipState/edges`` of the first edge of the outline to split.
    ///   - nodeIndex: The index of the world node whose plane splits it, in the map's nodes.
    ///   - face: The face the outline belongs to.
    ///   - origin: The brush entity's origin, in world units.
    ///   - clipFlags: The frustum planes the entity straddles, one bit per plane.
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

    /// Sorts an outline's edges to the front and back of a plane, cutting those that cross it.
    ///
    /// Each side is closed along the cut with an edge between the points where the outline entered and left
    /// the front side. Index 0 of the result is the front and index 1 the back; a side with no edges is
    /// `nil`.
    ///
    /// - Parameters:
    ///   - firstEdge: The index in ``BrushClipState/edges`` of the first edge of the outline.
    ///   - normal: The plane's normal, in the entity's frame.
    ///   - planeDistance: The plane's distance along `normal`, in the entity's frame.
    /// - Returns: The first edge of the front list and of the back list, or `nil` when the clip buffers are
    ///   full, which drops the polygon as WinQuake does.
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
            guard brushClip.vertexCount < ScanLimits.brushVertexCapacity else { return nil }
            let fraction = lastDistance / (lastDistance - distance)
            let crossing = SIMD3(
                edge.start.x + fraction * (edge.end.x - edge.start.x),
                edge.start.y + fraction * (edge.end.y - edge.start.y),
                edge.start.z + fraction * (edge.end.z - edge.start.z))
            brushClip.vertexCount += 1
            guard brushClip.edgeCount < ScanLimits.brushEdgeCapacity - 1 else { return nil }
            appendBrushEdge(edge.start, crossing, to: &sides[lastSide])
            appendBrushEdge(crossing, edge.end, to: &sides[side])
            if side == 0 { brushClip.frontEnter = crossing } else { brushClip.frontExit = crossing }
            makesClippedEdge = true
        }
        if makesClippedEdge {
            guard brushClip.edgeCount < ScanLimits.brushEdgeCapacity - 2 else { return nil }
            appendBrushEdge(brushClip.frontExit, brushClip.frontEnter, to: &sides[0])
            appendBrushEdge(brushClip.frontEnter, brushClip.frontExit, to: &sides[1])
        }
        return sides
    }

    /// Adds an edge to the pool and puts it at the head of a list.
    ///
    /// - Parameters:
    ///   - start: The edge's first end.
    ///   - end: The edge's second end.
    ///   - list: The index of the first edge of the list to add to; it becomes the new edge's index.
    private func appendBrushEdge(_ start: SIMD3<Float>, _ end: SIMD3<Float>, to list: inout Int?) {
        let index = brushClip.edgeCount
        brushClip.edges[index] = BrushEdge(start: start, end: end, next: list)
        list = index
        brushClip.edgeCount += 1
    }
}
