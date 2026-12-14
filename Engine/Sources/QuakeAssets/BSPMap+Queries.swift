// SPDX-License-Identifier: GPL-2.0-or-later
// Traversals follow id Software's WinQuake model.c (Mod_PointInLeaf, Mod_DecompressVis),
// world.c (SV_HullPointContents) and r_light.c (RecursiveLightPoint).
import QuakeFoundation

/// The leaves potentially visible from one leaf: a bit per leaf, starting at leaf 1.
///
/// ``BSPMap/potentiallyVisibleSet(fromLeaf:)`` makes one by decompressing a leaf's row of the map's
/// visibility lump. Bit 0 of byte 0 stands for leaf 1, because leaf 0 is the solid leaf outside the
/// world and has no bit. The renderer uses a set to skip faces in leaves the camera can't see, as
/// WinQuake's `R_MarkLeaves` does with the output of `Mod_DecompressVis`.
///
/// ```swift
/// let visible = try map.potentiallyVisibleSet(fromLeaf: map.leafIndex(containing: eye))
/// let canSee = visible.contains(leaf: 12)
/// ```
public struct PotentiallyVisibleSet: Sendable, Equatable {
    /// The decompressed row: bit `n % 8` of byte `n / 8` is set when leaf `n + 1` is visible.
    public let bits: [UInt8]

    /// Returns a set in which every leaf is visible.
    ///
    /// Used for the solid leaf 0 and for maps compiled without visibility.
    ///
    /// - Parameter leafCount: The number of leaves that have a bit, which is the world's visible leaf count.
    /// - Returns: A set of `(leafCount + 7) / 8` bytes with every bit set.
    static func all(leafCount: Int) -> PotentiallyVisibleSet {
        PotentiallyVisibleSet(bits: Array(repeating: 0xff, count: (leafCount + 7) / 8))
    }

    /// Returns `true` if the leaf at `index` is in the set; otherwise, `false`.
    ///
    /// Leaf 0, negative indices and indices beyond the row are never in the set.
    ///
    /// - Parameter index: The leaf's index in ``BSPMap/leaves``.
    /// - Returns: Whether the leaf's bit is set.
    public func contains(leaf index: Int) -> Bool {
        let bit = index - 1
        guard bit >= 0, bit / 8 < bits.count else { return false }
        return bits[bit / 8] & (1 << (bit % 8)) != 0
    }
}

extension BSPMap {
    /// Returns the indices of a face's vertices in winding order.
    ///
    /// Each signed surface edge of the face contributes its first vertex, or its second when the edge
    /// is walked backwards (a negative value).
    ///
    /// ```swift
    /// let corners = map.vertexIndices(ofFace: 0).map { map.vertices[$0] }
    /// ```
    ///
    /// - Parameter index: The face's index in ``BSPMap/faces``.
    /// - Returns: Indices into ``BSPMap/vertices``, one for each of the face's surface edges.
    public func vertexIndices(ofFace index: Int) -> [Int] {
        surfaceEdges[faces[index].surfaceEdgeRange].map { signedEdge in
            signedEdge >= 0 ? edges[signedEdge].x : edges[-signedEdge].y
        }
    }

    /// Returns the index of the world leaf that contains `point`.
    ///
    /// The search walks the world's rendering tree from its root, as WinQuake's `Mod_PointInLeaf` does.
    /// A point exactly on a plane goes to the back.
    ///
    /// ```swift
    /// let leaf = map.leafIndex(containing: camera.origin)
    /// ```
    ///
    /// - Parameter point: A position in world units.
    /// - Returns: An index into ``BSPMap/leaves``.
    public func leafIndex(containing point: SIMD3<Float>) -> Int {
        var child = world.pointHullRoot
        while true {
            switch child {
            case .leaf(let leafIndex):
                return leafIndex
            case .node(let index):
                let node = nodes[index]
                child = node.child(onBackSide: !(planes[node.planeIndex].signedDistance(to: point) > 0))
            }
        }
    }

    /// Returns what fills `point` in one of a model's hulls.
    ///
    /// For the point hull the search walks the rendering tree to a leaf and returns that leaf's contents.
    /// For the player and large hulls it walks the model's clip nodes until it reaches a contents value.
    /// A point exactly on a plane goes to the front. This follows WinQuake's `SV_HullPointContents`
    /// (`world.c`).
    ///
    /// ```swift
    /// let contents = try map.contents(at: origin, hull: .player)
    /// if contents == .water { /* underwater */ }
    /// ```
    ///
    /// - Parameters:
    ///   - point: A position in the model's own space, in world units.
    ///   - modelIndex: The model's index in ``BSPMap/submodels``; 0 is the world.
    ///   - hull: Which of the model's three hulls to search.
    /// - Returns: The contents of the region that holds `point`.
    /// - Throws: `MalformedDataError` when `modelIndex` isn't a model of the map.
    public func contents(at point: SIMD3<Float>, model modelIndex: Int = 0, hull: CollisionHull = .point) throws
        -> BSPContents
    {
        guard submodels.indices.contains(modelIndex) else {
            throw MalformedDataError(file: file, section: "models", offset: 0, reason: "unknown model \(modelIndex)")
        }
        let model = submodels[modelIndex]
        switch hull {
        case .point:
            var child = model.pointHullRoot
            while true {
                switch child {
                case .leaf(let leafIndex):
                    return leaves[leafIndex].contents
                case .node(let index):
                    let node = nodes[index]
                    child = node.child(onBackSide: planes[node.planeIndex].signedDistance(to: point) < 0)
                }
            }
        case .player, .large:
            var child = model.clipHullRoots[hull.rawValue - 1]
            while true {
                switch child {
                case .contents(let contents):
                    return contents
                case .node(let index):
                    let node = clipNodes[index]
                    child = node.child(onBackSide: planes[node.planeIndex].signedDistance(to: point) < 0)
                }
            }
        }
    }

    /// Returns the potentially visible set of a leaf, decompressed from the visibility lump.
    ///
    /// The lump stores literal bytes, where a zero byte is followed by the number of zero bytes it
    /// stands for, as WinQuake's `Mod_DecompressVis` reads it. Leaf 0, and any leaf without a
    /// visibility offset, sees every leaf.
    ///
    /// ```swift
    /// let visible = try map.potentiallyVisibleSet(fromLeaf: leaf)
    /// ```
    ///
    /// - Parameter index: The leaf's index in ``BSPMap/leaves``.
    /// - Returns: One bit for each of the world's visible leaves, starting at leaf 1.
    /// - Throws: `MalformedDataError` when `index` isn't a leaf of the map, the row runs past the end of
    ///   the lump, or a zero run is empty or longer than the row.
    public func potentiallyVisibleSet(fromLeaf index: Int) throws -> PotentiallyVisibleSet {
        guard leaves.indices.contains(index) else {
            throw MalformedDataError(file: file, section: "leaves", offset: 0, reason: "invalid leaf \(index)")
        }
        let rowLength = (world.visibleLeafCount + 7) / 8
        guard index > 0, let offset = leaves[index].visibilityOffset else {
            return .all(leafCount: world.visibleLeafCount)
        }
        var row: [UInt8] = []
        row.reserveCapacity(rowLength)
        var cursor = offset
        func nextByte() throws -> UInt8 {
            try require(cursor < visibility.count, in: .visibility, record: cursor, "truncated row for leaf \(index)")
            defer { cursor += 1 }
            return visibility[cursor]
        }
        while row.count < rowLength {
            let byte = try nextByte()
            guard byte == 0 else {
                row.append(byte)
                continue
            }
            let runLength = Int(try nextByte())
            try require(
                runLength > 0 && runLength <= rowLength - row.count,
                in: .visibility, record: cursor - 1, "invalid zero run in leaf \(index)")
            row += repeatElement(0, count: runLength)
        }
        return PotentiallyVisibleSet(bits: row)
    }
}
