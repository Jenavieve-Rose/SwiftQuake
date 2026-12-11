// SPDX-License-Identifier: GPL-2.0-or-later
// Turning faces into edges and surfaces follows id Software's WinQuake r_draw.c (R_RenderFace,
// R_RenderBmodelFace).
import QuakeAssets
import QuakeFoundation

extension SoftwareRenderer {
    /// The highest surface slot a face may take (`surf_max`): the pool's size plus the slot before it.
    var surfaceLimit: Int { capacity.surfaces + 1 }

    /// Whether the pools can take a face with `edgeCount` edges; a face that does not fit is skipped. Pools that
    /// grow double instead.
    private func hasRoom(forEdges count: Int) -> Bool {
        if capacity.grows {
            if scan.surfaceCount >= surfaceLimit {
                scan.surfaces += Array(repeating: ScanSurface(), count: capacity.surfaces)
                capacity.surfaces *= 2
            }
            while (scan.edgeCount - EdgeNode.firstEmitted) + count + 4 >= capacity.edges {
                scan.edges += Array(repeating: ScanEdge(), count: capacity.edges)
                capacity.edges *= 2
            }
        }
        guard scan.surfaceCount < surfaceLimit,
            (scan.edgeCount - EdgeNode.firstEmitted) + count + 4 < capacity.edges
        else {
            scan.poolRefusalCount += 1
            return false
        }
        return true
    }

    private func beginFace() {
        emitter.emitted = false
        emitter.nearInverseDepth = 0
        emitter.tracksDepthOnly = false
        emitter.lastVertexValid = false
    }

    /// R_RenderFace: emits a brush face's edges, reusing world edges already emitted this frame, and adds
    /// its surface if any edge reached the screen.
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

    // A world edge emitted earlier this frame is shared; one wholly off screen this frame is skipped.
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

    // The two edges along the left and right frustum planes that close a clipped outline. The right one only
    // tracks depth: the right plane's own edges already bound the spans.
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

    /// R_RenderBmodelFace: emits the edges of a brush entity's face after it was split into a world leaf.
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

    // The new surface and the plane of inverse depth across the screen that its spans are drawn with.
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
