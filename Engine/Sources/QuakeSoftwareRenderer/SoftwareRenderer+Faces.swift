// SPDX-License-Identifier: GPL-2.0-or-later
// Turning faces into edges and surfaces follows id Software's WinQuake r_draw.c (R_RenderFace,
// R_RenderBmodelFace).
import QuakeAssets
import QuakeFoundation

extension SoftwareRenderer {
    /// The surface slot one past the last that a face may take (`surf_max`).
    var surfaceLimit: Int { ScanLimits.surfaceCapacity + 1 }

    /// Returns `true` if the pools can take a face with `count` edges; otherwise, `false`.
    ///
    /// A face that doesn't fit is skipped. A small margin is kept for the edges that close a clipped outline.
    ///
    /// - Parameter count: The number of edges the face has.
    /// - Returns: Whether the face fits.
    private func hasRoom(forEdges count: Int) -> Bool {
        guard scan.surfaceCount < surfaceLimit else { return false }
        return (scan.edgeCount - EdgeNode.firstEmitted) + count + 4 < ScanLimits.edgeCapacity
    }

    /// Resets the emitter's per-face state before a face's first edge.
    ///
    /// The face has emitted nothing, its nearest depth is zero, edges are emitted rather than only tracked
    /// for depth, and no projected vertex is carried over from the previous face.
    private func beginFace() {
        emitter.emitted = false
        emitter.nearInverseDepth = 0
        emitter.tracksDepthOnly = false
        emitter.lastVertexValid = false
    }

    /// Emits a brush face's edges and adds its surface if any edge reached the screen.
    ///
    /// This is WinQuake's `R_RenderFace`. World edges already emitted this frame are reused instead of
    /// projected again. A face that doesn't fit in the edge and surface pools is skipped.
    ///
    /// ```swift
    /// renderFace(FaceReference(brush: model.brush, surface: face), clipFlags: clipFlags)
    /// ```
    ///
    /// - Parameters:
    ///   - face: The face to draw: which prepared brush, and which surface in it.
    ///   - clipFlags: The frustum planes the face may cross, one bit per plane.
    func renderFace(_ face: FaceReference, clipFlags: UInt8) {
        guard let brush = world?.brushes[face.brush] else { return }
        let surface = brush.tables.surfaces[face.surface]
        guard hasRoom(forEdges: surface.surfaceEdgeRange.count) else { return }
        beginFace()
        var makesLeftEdge = false
        var makesRightEdge = false
        let isWorldMap = face.brush == 0
        for surfaceEdge in surface.surfaceEdgeRange {
            let signed = brush.map.surfaceEdges[surfaceEdge]
            let edgeIndex = abs(signed)
            if !isInSubmodel, reusesCachedEdge(edgeIndex) {
                emitter.lastVertexValid = false
                continue
            }
            emitter.cacheEntry = .emitted(index: scan.edgeCount)
            emitter.owner = isWorldMap ? edgeIndex : nil
            emitter.leftClipped = false
            emitter.rightClipped = false
            let vertices = brush.map.edges[edgeIndex]
            let (first, second) = signed > 0 ? (vertices.x, vertices.y) : (vertices.y, vertices.x)
            clipEdge(brush.map.vertices[first], brush.map.vertices[second], planes: clipFlags)
            if isWorldMap { world?.edgeCache[edgeIndex] = emitter.cacheEntry }
            makesLeftEdge = makesLeftEdge || emitter.leftClipped
            makesRightEdge = makesRightEdge || emitter.rightClipped
            emitter.lastVertexValid = true
        }
        closeClippedOutline(left: makesLeftEdge, right: makesRightEdge, clipFlags: clipFlags, resetsVertex: true)
        guard emitter.emitted else { return }
        addSurface(face, flags: surface.flags, planeIndex: surface.planeIndex, brush: brush, key: currentKey)
        currentKey &+= 1
    }

    /// Returns `true` if a world edge needs no emitting because an earlier face this frame already dealt
    /// with it; otherwise, `false`.
    ///
    /// An edge emitted earlier this frame is shared with the current surface, and one that was wholly off
    /// screen this frame is skipped.
    ///
    /// - Parameter edgeIndex: The index of the edge in the world map's edges.
    /// - Returns: Whether the edge is already handled.
    private func reusesCachedEdge(_ edgeIndex: Int) -> Bool {
        guard let entry = world?.edgeCache[edgeIndex] else { return false }
        switch entry {
        case .fullyClipped(let frame):
            return frame == frameCount
        case .emitted(let index):
            guard index < scan.edgeCount, scan.edges[index].owner == edgeIndex else { return false }
            emitCachedEdge(index)
            return true
        case .uncacheable:
            return false
        }
    }

    /// Emits the edges along the left and right frustum planes that close a clipped outline.
    ///
    /// The right one only tracks depth, because the right plane's own edges already bound the spans.
    ///
    /// - Parameters:
    ///   - left: Whether any edge of the face was cut by the left plane.
    ///   - right: Whether any edge of the face was cut by the right plane.
    ///   - clipFlags: The frustum planes the face may cross; the closing edges are clipped against the
    ///     planes after the one they lie on.
    ///   - resetsVertex: Whether to forget the last projected vertex before each closing edge.
    private func closeClippedOutline(left: Bool, right: Bool, clipFlags: UInt8, resetsVertex: Bool) {
        if left {
            emitter.owner = nil
            if resetsVertex { emitter.lastVertexValid = false }
            clipEdge(emitter.leftExit, emitter.leftEnter, planes: clipFlags & (clipFlags &- 1))
        }
        if right {
            emitter.owner = nil
            if resetsVertex { emitter.lastVertexValid = false }
            emitter.tracksDepthOnly = true
            let afterRight = clipFlags & ~UInt8((1 << (ClipSide.right + 1)) - 1)
            clipEdge(emitter.rightExit, emitter.rightEnter, planes: afterRight)
        }
    }

    /// Emits the edges of a brush entity's face after it was split into a world leaf.
    ///
    /// This is WinQuake's `R_RenderBmodelFace`. The edges come from the clip pool's list, not from the map,
    /// and the surface made is marked as part of a submodel and keyed by the leaf it landed in.
    ///
    /// ```swift
    /// renderBrushModelFace(face, firstEdge: edges, clipFlags: clipFlags)
    /// ```
    ///
    /// - Parameters:
    ///   - face: The face the piece belongs to.
    ///   - firstEdge: The index in the brush clip pool of the piece's first edge, or `nil` for no edges.
    ///   - clipFlags: The frustum planes the piece may cross, one bit per plane.
    func renderBrushModelFace(_ face: FaceReference, firstEdge: Int?, clipFlags: UInt8) {
        guard let brush = world?.brushes[face.brush] else { return }
        let surface = brush.tables.surfaces[face.surface]
        guard hasRoom(forEdges: surface.surfaceEdgeRange.count) else { return }
        emitter.owner = nil
        beginFace()
        var makesLeftEdge = false
        var makesRightEdge = false
        var current = firstEdge
        while let index = current {
            emitter.leftClipped = false
            emitter.rightClipped = false
            clipEdge(brushClip.edges[index].start, brushClip.edges[index].end, planes: clipFlags)
            makesLeftEdge = makesLeftEdge || emitter.leftClipped
            makesRightEdge = makesRightEdge || emitter.rightClipped
            current = brushClip.edges[index].next
        }
        closeClippedOutline(left: makesLeftEdge, right: makesRightEdge, clipFlags: clipFlags, resetsVertex: false)
        guard emitter.emitted else { return }
        addSurface(face, flags: surface.flags, planeIndex: surface.planeIndex, brush: brush, key: currentBrushKey)
        scan.surfaces[scan.surfaceCount - 1].isInSubmodel = true
    }

    /// Adds a surface for a face to the scan.
    ///
    /// The surface carries the plane of inverse depth across the screen that its spans are drawn with.
    ///
    /// - Parameters:
    ///   - face: The face the surface draws.
    ///   - flags: The face's surface flags.
    ///   - planeIndex: The index of the face's plane in the map's planes.
    ///   - brush: The prepared brush the face belongs to.
    ///   - key: The sort key that orders the surface against the others.
    private func addSurface(
        _ face: FaceReference, flags: SurfaceFlags, planeIndex: Int, brush: PreparedBrush, key: Int32
    ) {
        let plane = brush.map.planes[planeIndex]
        var surface = ScanSurface()
        surface.face = face
        surface.nearInverseDepth = emitter.nearInverseDepth
        surface.flags = flags
        surface.isInSubmodel = isInSubmodel
        surface.entity = currentEntity
        surface.key = key
        let normal = view.transform(plane.normal)
        let distanceInverse = Float(1.0 / Double(plane.distance - CMath.dot(view.modelOrigin, plane.normal)))
        surface.inverseDepthStepU = normal.x * projection.xScaleInverse * distanceInverse
        surface.inverseDepthStepV = -normal.y * projection.yScaleInverse * distanceInverse
        surface.inverseDepthOrigin =
            normal.z * distanceInverse - projection.xCenter * surface.inverseDepthStepU - projection.yCenter
            * surface.inverseDepthStepV
        scan.surfaces[scan.surfaceCount] = surface
        scan.surfaceCount += 1
    }
}
