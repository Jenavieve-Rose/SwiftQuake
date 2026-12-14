// SPDX-License-Identifier: GPL-2.0-or-later
// The world walk follows id Software's WinQuake r_main.c (R_MarkLeaves), r_bsp.c (R_RenderWorld,
// R_RecursiveWorldNode) and r_efrag.c (R_StoreEfrags).
import QuakeAssets
import QuakeFoundation

extension SoftwareRenderer {
    /// Faces this close to edge-on are treated as facing away (`BACKFACE_EPSILON`).
    static let backfaceEpsilon = 0.01

    /// Stamps every leaf in the camera leaf's potentially visible set, and their ancestors, as visible.
    ///
    /// This is `R_MarkLeaves` (`r_main.c`). A new stamp is made only when the camera has moved to a
    /// different leaf, so the stamps stay the same while it stays in one. ``renderWorld()`` then draws only
    /// the nodes and leaves that carry the current stamp.
    ///
    /// - Parameters:
    ///   - viewLeaf: The index of the leaf the camera is in.
    ///   - visible: The set of leaves visible from `viewLeaf`.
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

    /// Walks the world front to back from the camera, emitting the faces it can see.
    ///
    /// This is `R_RenderWorld` (`r_bsp.c`). It does nothing until a level is loaded.
    func renderWorld() {
        guard let brush = world?.brushes[0] else { return }
        currentEntity = 0
        view.modelOrigin = view.origin
        walkWorld(.node(0), clipFlags: ClipSide.all, map: brush.map, tables: brush.tables)
    }

    /// Visits a node or leaf and everything under it, nearer side first.
    ///
    /// This is `R_RecursiveWorldNode` (`r_bsp.c`). A node or leaf that isn't marked visible this frame, or
    /// whose bounds lie outside the view frustum, ends the walk of its branch. At a node the side of its
    /// plane the camera is on is walked first, then the node's own faces are emitted, then the far side.
    ///
    /// - Parameters:
    ///   - child: The node or leaf to visit.
    ///   - clipFlags: A bit for each of the four frustum planes the bounds may still cross; a clear bit
    ///     means the whole branch is inside that plane.
    ///   - map: The world's map.
    ///   - tables: The world's face tables.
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

    /// Returns `true` if a node's or leaf's bounds are at least partly inside the frustum; otherwise, `false`.
    ///
    /// Each frustum plane the box straddles stays in the clip flags; a box wholly inside a plane has its
    /// flag cleared, so its children skip that plane's test. A box wholly outside one plane is culled.
    ///
    /// - Parameters:
    ///   - bounds: The bounding box, in world units.
    ///   - flags: The frustum planes still to test, one bit each. Planes the box is wholly inside are
    ///     cleared on return.
    /// - Returns: Whether the box can be seen.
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

    /// Marks a visible leaf's faces for this frame, adds its static entities and gives it the next key.
    ///
    /// - Parameters:
    ///   - index: The leaf's index in the map.
    ///   - leaf: The leaf.
    ///   - map: The world's map, whose mark surfaces name the leaf's faces.
    private func enterLeaf(_ index: Int, leaf: BSPMap.Leaf, map: BSPMap) {
        for mark in leaf.markSurfaceRange {
            world?.surfaceVisibleFrame[map.markSurfaces[mark]] = frameCount
        }
        storeStaticEntities(inLeaf: index)
        world?.leafKey[index] = currentKey
        currentKey &+= 1
    }

    /// Emits a node's faces that face the camera and lie in a visible leaf, then takes one key for all of them.
    ///
    /// A camera within ``backfaceEpsilon`` of the plane sees none of the faces.
    ///
    /// - Parameters:
    ///   - faces: The node's range of faces in the map's face array.
    ///   - distance: The camera's signed distance from the node's plane; negative is the back side.
    ///   - clipFlags: The frustum planes the faces may still cross.
    ///   - tables: The world's face tables.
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

    /// Adds the static entities filed under a leaf to the draw list, each once per frame.
    ///
    /// This is `R_StoreEfrags` (`r_efrag.c`). The list stops growing at ``ScanCapacity/visibleEntities``, not
    /// counting the world: WinQuake's `MAX_VISEDICTS` (256) under the classic profile, and no limit under the
    /// extended one.
    ///
    /// - Parameter leaf: The index of the leaf being entered.
    private func storeStaticEntities(inLeaf leaf: Int) {
        guard let fragments = world?.staticFragments[leaf], !fragments.isEmpty else { return }
        for staticIndex in fragments {
            guard world?.staticVisibleFrame[staticIndex] != frameCount,
                entities.count - 1 < capacity.visibleEntities
            else { continue }
            entities.append(staticPoses[staticIndex])
            world?.staticVisibleFrame[staticIndex] = frameCount
        }
    }
}

/// Parent links for the world's nodes and leaves (`mnode_t.parent`), built once per level.
///
/// A BSP map's nodes only point down to their children. ``SoftwareRenderer/markLeaves(viewLeaf:visible:)``
/// walks up from each visible leaf to the root, so it needs each node's and leaf's parent.
///
/// ```swift
/// let parents = WorldParents(map: map)
/// let first = parents.leafParent[leaf]  // the node above the leaf, or nil if there is none
/// ```
struct WorldParents: Sendable {
    /// The index of each node's parent node, by node index, or `nil` for the root.
    let nodeParent: [Int?]

    /// The index of each leaf's parent node, by leaf index, or `nil` for a leaf no node refers to.
    let leafParent: [Int?]

    /// Creates the parent links for every node and leaf of a map.
    ///
    /// - Parameter map: The map whose nodes are walked.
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
