// SPDX-License-Identifier: GPL-2.0-or-later
// The world walk follows id Software's WinQuake r_main.c (R_MarkLeaves), r_bsp.c (R_RenderWorld,
// R_RecursiveWorldNode) and r_efrag.c (R_StoreEfrags).
import QuakeAssets
import QuakeFoundation

extension SoftwareRenderer {
    /// Faces this close to edge-on are treated as facing away (`BACKFACE_EPSILON`).
    static let backfaceEpsilon = 0.01

    /// R_MarkLeaves: stamps every leaf in the camera leaf's potentially visible set, and their ancestors.
    func markLeaves(viewLeaf: Int, visible: PotentiallyVisibleSet) {
        guard oldViewLeaf != viewLeaf, let map = world?.map, let parents = world?.parents else { return }
        visibleFrameCount += 1
        oldViewLeaf = viewLeaf
        for leaf in 1...max(1, map.world.visibleLeafCount) where visible.contains(leaf: leaf) {
            guard map.leaves.indices.contains(leaf) else { continue }
            world?.leafVisibleFrame[leaf] = visibleFrameCount
            var node = parents.leafParent[leaf]
            while let current = node, world?.nodeVisibleFrame[current] != visibleFrameCount {
                world?.nodeVisibleFrame[current] = visibleFrameCount
                node = parents.nodeParent[current]
            }
        }
    }

    /// R_RenderWorld: walks the world front to back from the camera, emitting faces.
    func renderWorld() {
        guard let brush = world?.brushes[0] else { return }
        currentEntity = 0
        view.modelOrigin = view.origin
        walkWorld(.node(0), clipFlags: ClipSide.all, map: brush.map, tables: brush.tables)
    }

    // R_RecursiveWorldNode.
    private func walkWorld(_ child: BSPChild, clipFlags: UInt8, map: BSPMap, tables: BrushSurfaces) {
        var flags = clipFlags
        switch child {
        case .leaf(let index):
            let leaf = map.leaves[index]
            guard leaf.contents != .solid, world?.leafVisibleFrame[index] == visibleFrameCount else { return }
            guard boundsInsideFrustum(leaf.bounds, flags: &flags) else { return }
            enterLeaf(index, leaf: leaf, map: map)
        case .node(let index):
            let node = map.nodes[index]
            guard world?.nodeVisibleFrame[index] == visibleFrameCount else { return }
            guard boundsInsideFrustum(node.bounds, flags: &flags) else { return }
            let plane = map.planes[node.planeIndex]
            let distance = Double(plane.signedDistance(to: view.modelOrigin))
            let isBehind = distance < 0
            walkWorld(node.child(onBackSide: isBehind), clipFlags: flags, map: map, tables: tables)
            emitNodeFaces(node.faceRange, distance: distance, clipFlags: flags, tables: tables)
            walkWorld(node.child(onBackSide: !isBehind), clipFlags: flags, map: map, tables: tables)
        }
    }

    // Each frustum plane the box straddles stays in the clip flags; a box wholly outside one is culled.
    private func boundsInsideFrustum(_ bounds: BSPBounds, flags: inout UInt8) -> Bool {
        guard flags != 0 else { return true }
        let corners: [6 of Float] = [
            bounds.minimum.x, bounds.minimum.y, bounds.minimum.z, bounds.maximum.x, bounds.maximum.y,
            bounds.maximum.z,
        ]
        for plane in 0..<4 where flags & (1 << plane) != 0 {
            let indexes = view.frustumIndexes[plane]
            let clip = view.clipPlanes[plane]
            let reject = SIMD3(corners[indexes[0]], corners[indexes[1]], corners[indexes[2]])
            if Double(CMath.dot(reject, clip.normal)) - Double(clip.distance) <= 0 { return false }
            let accept = SIMD3(corners[indexes[3]], corners[indexes[4]], corners[indexes[5]])
            if Double(CMath.dot(accept, clip.normal)) - Double(clip.distance) >= 0 { flags &= ~(1 << plane) }
        }
        return true
    }

    // A visible leaf marks its faces for this frame, adds its static entities and takes the next key.
    private func enterLeaf(_ index: Int, leaf: BSPMap.Leaf, map: BSPMap) {
        for mark in leaf.markSurfaceRange {
            world?.surfaceVisibleFrame[map.markSurfaces[mark]] = frameCount
        }
        storeStaticEntities(inLeaf: index)
        world?.leafKey[index] = currentKey
        currentKey &+= 1
    }

    // Faces on the node's plane, facing the camera and in a visible leaf, then one key for all of them.
    private func emitNodeFaces(_ faces: Range<Int>, distance: Double, clipFlags: UInt8, tables: BrushSurfaces) {
        guard !faces.isEmpty else { return }
        if distance < -Self.backfaceEpsilon {
            for face in faces
            where tables.surfaces[face].flags.contains(.planeBack)
                && world?.surfaceVisibleFrame[face] == frameCount
            {
                renderFace(FaceReference(brush: 0, surface: face), clipFlags: clipFlags)
            }
        } else if distance > Self.backfaceEpsilon {
            for face in faces
            where !tables.surfaces[face].flags.contains(.planeBack)
                && world?.surfaceVisibleFrame[face] == frameCount
            {
                renderFace(FaceReference(brush: 0, surface: face), clipFlags: clipFlags)
            }
        }
        currentKey &+= 1
    }

    /// R_StoreEfrags: static entities filed under a leaf join the draw list once per frame.
    private func storeStaticEntities(inLeaf leaf: Int) {
        guard let fragments = world?.staticFragments[leaf], !fragments.isEmpty else { return }
        for staticIndex in fragments {
            guard world?.staticVisibleFrame[staticIndex] != frameCount,
                entities.count - 1 < ScanLimits.visibleEntityCapacity
            else { continue }
            entities.append(staticPoses[staticIndex])
            world?.staticVisibleFrame[staticIndex] = frameCount
        }
    }
}

/// Parent links for the world's nodes and leaves (`mnode_t.parent`), built once per level.
struct WorldParents: Sendable {
    let nodeParent: [Int?]
    let leafParent: [Int?]

    init(map: BSPMap) {
        var nodeParent = [Int?](repeating: nil, count: map.nodes.count)
        var leafParent = [Int?](repeating: nil, count: map.leaves.count)
        for (index, node) in map.nodes.enumerated() {
            for child in [node.front, node.back] {
                switch child {
                case .node(let childIndex): nodeParent[childIndex] = index
                case .leaf(let leafIndex): leafParent[leafIndex] = index
                }
            }
        }
        self.nodeParent = nodeParent
        self.leafParent = leafParent
    }
}
