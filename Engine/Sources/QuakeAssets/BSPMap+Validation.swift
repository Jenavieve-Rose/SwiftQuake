// SPDX-License-Identifier: GPL-2.0-or-later
// Limits follow id Software's WinQuake model.c, which stops with Sys_Error on the same conditions.
import Foundation
import QuakeFoundation

extension BSPMap {
    /// The most texels a face's lightmap may span along either axis.
    ///
    /// WinQuake's software lightmap buffer holds 18 × 18 samples, so a face spans at most 256 texels.
    /// Faces with the `special` texture flag are exempt.
    public static let maximumSurfaceExtent = 256
    /// The largest texture coordinate, in either direction, that a face vertex may have.
    ///
    /// Coordinates beyond 2²⁸ overflow the software rasterizer's 16.16 fixed point.
    static let maximumTextureCoordinate: Float = 268_435_456

    /// Returns an error that names a record of a lump, with its position in the file.
    ///
    /// - Parameters:
    ///   - lump: The lump that holds the record.
    ///   - index: The record's index within the lump.
    ///   - reason: What is wrong with the record.
    /// - Returns: A `MalformedDataError` whose offset is the start of the record.
    func error(in lump: Lump, record index: Int, _ reason: String) -> MalformedDataError {
        MalformedDataError(
            file: file, section: lump.name,
            offset: lumpOffsets[lump.rawValue] + index * lump.recordSize, reason: reason)
    }

    /// Throws an error about a record of a lump unless `condition` holds.
    ///
    /// - Parameters:
    ///   - condition: The fact that must be true.
    ///   - lump: The lump that holds the record.
    ///   - index: The record's index within the lump.
    ///   - reason: The message for the error, evaluated only when `condition` is false.
    /// - Throws: `MalformedDataError`, from ``error(in:record:_:)``, when `condition` is false.
    func require(_ condition: Bool, in lump: Lump, record index: Int, _ reason: @autoclosure () -> String) throws {
        guard condition else { throw error(in: lump, record: index, reason()) }
    }

    /// Checks every index and range in the map, so later code can use them without bounds checks.
    ///
    /// The map must have a world model, a leaf and a node. Then it checks surfaces, leaves and models,
    /// and both trees.
    ///
    /// - Throws: `MalformedDataError` for the first record that refers outside its target or closes a
    ///   cycle in a tree.
    func validateReferences() throws {
        try require(
            !submodels.isEmpty && !leaves.isEmpty && !nodes.isEmpty, in: .models, record: 0, "missing world hierarchy")
        try validateSurfaces()
        try validateLeavesAndModels()
        try validateTrees()
    }

    /// Checks the edges, surface edges, texture info, faces and mark surfaces.
    ///
    /// - Throws: `MalformedDataError` for the first record with an index or range outside its target.
    private func validateSurfaces() throws {
        for (index, edge) in edges.enumerated() {
            try require(
                vertices.indices.contains(edge.x) && vertices.indices.contains(edge.y),
                in: .edges, record: index, "invalid vertex")
        }
        for (index, surfaceEdge) in surfaceEdges.enumerated() {
            try require(
                edges.indices.contains(abs(surfaceEdge)), in: .surfaceEdges, record: index, "invalid signed edge")
        }
        for (index, info) in textureInfo.enumerated() {
            try require(
                textures.isEmpty || textures.indices.contains(info.textureIndex),
                in: .textureInfo, record: index, "invalid miptexture")
        }
        for (index, face) in faces.enumerated() {
            try require(
                planes.indices.contains(face.planeIndex)
                    && textureInfo.indices.contains(face.textureInfoIndex)
                    && face.surfaceEdgeRange.count >= 3
                    && face.surfaceEdgeRange.upperBound <= surfaceEdges.count,
                in: .faces, record: index, "invalid face topology")
            try require(
                (0..<face.lightStyleCount).allSatisfy { face.lightStyles[$0] < 64 }, in: .faces, record: index,
                "invalid light style")
        }
        for (index, faceIndex) in markSurfaces.enumerated() {
            try require(faces.indices.contains(faceIndex), in: .markSurfaces, record: index, "invalid face index")
        }
    }

    /// Checks that each leaf's mark surfaces and visibility offset, and each model's ranges and hull roots,
    /// are in bounds.
    ///
    /// Of a model's clip hulls only the first two are checked: the player's and the large monster's.
    ///
    /// - Throws: `MalformedDataError` for the first leaf or model that refers outside its target.
    private func validateLeavesAndModels() throws {
        for (index, leaf) in leaves.enumerated() {
            try require(
                leaf.markSurfaceRange.upperBound <= markSurfaces.count, in: .leaves, record: index,
                "invalid marksurfaces")
            // The retail pickup models store offset zero for leaf zero alongside an empty visibility lump.
            let isUnusedSolidLeafOffset = index == 0 && visibility.isEmpty && leaf.visibilityOffset == 0
            try require(
                isUnusedSolidLeafOffset || leaf.visibilityOffset.map(visibility.indices.contains) ?? true,
                in: .leaves, record: index, "invalid visibility offset")
        }
        for (index, model) in submodels.enumerated() {
            try require(
                model.visibleLeafCount >= 0 && model.visibleLeafCount < leaves.count
                    && model.faceRange.upperBound <= faces.count,
                in: .models, record: index, "invalid model ranges")
            try require(isValid(model.pointHullRoot), in: .models, record: index, "invalid point hull root")
            for hull in 0..<2 {
                try require(isValid(model.clipHullRoots[hull]), in: .models, record: index, "invalid clip hull root")
            }
        }
    }

    /// Checks node and clip node references, and the absence of cycles in either tree.
    ///
    /// - Throws: `MalformedDataError` for the first node that refers outside its target or closes a cycle.
    private func validateTrees() throws {
        for (index, node) in nodes.enumerated() {
            try require(
                planes.indices.contains(node.planeIndex) && node.faceRange.upperBound <= faces.count,
                in: .nodes, record: index, "invalid node plane or faces")
            try require(isValid(node.front) && isValid(node.back), in: .nodes, record: index, "invalid node child")
        }
        for (index, node) in clipNodes.enumerated() {
            try require(planes.indices.contains(node.planeIndex), in: .clipNodes, record: index, "invalid clip plane")
            try require(isValid(node.front) && isValid(node.back), in: .clipNodes, record: index, "invalid clip child")
        }
        try requireAcyclic(nodeCount: nodes.count, in: .nodes) { index in
            [nodes[index].front, nodes[index].back].compactMap { child in
                if case .node(let next) = child { next } else { nil }
            }
        }
        try requireAcyclic(nodeCount: clipNodes.count, in: .clipNodes) { index in
            [clipNodes[index].front, clipNodes[index].back].compactMap { child in
                if case .node(let next) = child { next } else { nil }
            }
        }
    }

    /// Returns where a face's lightmap sits, after checking its samples lie inside the lighting lump.
    ///
    /// The extents come from the range of texture coordinates over the face's vertices, rounded out to
    /// multiples of 16 texels, as WinQuake's `CalcSurfaceExtents` does. Faces without the `special`
    /// texture flag may span at most ``maximumSurfaceExtent`` texels.
    ///
    /// - Parameter index: The face's index in ``BSPMap/faces``.
    /// - Returns: The face's lightmap position and size in texture space.
    /// - Throws: `MalformedDataError` when a texture coordinate is beyond ``maximumTextureCoordinate``,
    ///   the face is too large, or its light samples run past the end of the lighting lump.
    func validatedSurfaceExtents(ofFace index: Int) throws -> SurfaceExtents {
        let face = faces[index]
        let info = textureInfo[face.textureInfoIndex]
        var minimum = SIMD2<Float>(repeating: .greatestFiniteMagnitude)
        var maximum = SIMD2<Float>(repeating: -.greatestFiniteMagnitude)
        for vertexIndex in vertexIndices(ofFace: index) {
            let coordinates = info.textureCoordinates(of: vertices[vertexIndex])
            try require(
                all(coordinates .<= Self.maximumTextureCoordinate)
                    && all(coordinates .>= -Self.maximumTextureCoordinate),
                in: .faces, record: index, "unrepresentable texture coordinate")
            minimum = pointwiseMin(minimum, coordinates)
            maximum = pointwiseMax(maximum, coordinates)
        }
        let firstSample = SIMD2<Int>((minimum / 16).rounded(.down))
        let lastSample = SIMD2<Int>((maximum / 16).rounded(.up))
        let extents = SurfaceExtents(textureMinimum: firstSample &* 16, size: (lastSample &- firstSample) &* 16)

        if !info.flags.contains(.special) {
            try require(
                all(extents.size .<= Self.maximumSurfaceExtent), in: .faces, record: index, "bad surface extents")
        }
        if let lightmapOffset = face.lightmapOffset {
            let sampleCount = extents.sampleCount.x * extents.sampleCount.y * face.lightStyleCount
            try require(
                lightmapOffset < lighting.count && sampleCount <= lighting.count - lightmapOffset,
                in: .faces, record: index, "invalid light sample range")
        }
        return extents
    }

    /// Decodes every distinct visibility row once, so a corrupt row fails at load instead of in play.
    ///
    /// - Throws: `MalformedDataError` from ``potentiallyVisibleSet(fromLeaf:)`` for the first bad row.
    func validateVisibility() throws {
        var checkedOffsets = Set<Int>()
        for (index, leaf) in leaves.enumerated().dropFirst() {
            guard let offset = leaf.visibilityOffset, checkedOffsets.insert(offset).inserted else { continue }
            _ = try potentiallyVisibleSet(fromLeaf: index)
        }
    }

    /// Returns `true` if `child` names a node or leaf that exists; otherwise, `false`.
    ///
    /// - Parameter child: A child of a rendering-tree node, or a model's point hull root.
    /// - Returns: Whether the index is in range.
    private func isValid(_ child: BSPChild) -> Bool {
        switch child {
        case .node(let index): nodes.indices.contains(index)
        case .leaf(let index): leaves.indices.contains(index)
        }
    }

    /// Returns `true` if `child` names a clip node that exists or holds a contents value; otherwise, `false`.
    ///
    /// - Parameter child: A child of a clip node, or a model's clip hull root.
    /// - Returns: Whether the index is in range.
    private func isValid(_ child: ClipChild) -> Bool {
        switch child {
        case .node(let index): clipNodes.indices.contains(index)
        case .contents: true
        }
    }

    /// Throws if following the children of any node ever returns to a node still being visited.
    ///
    /// The search is depth-first with three colours: a grey node reached again closes a cycle.
    ///
    /// - Parameters:
    ///   - nodeCount: The number of nodes in the tree.
    ///   - lump: The lump the nodes come from, named in the error.
    ///   - children: Returns the node indices that a node's children refer to, skipping leaves and contents.
    /// - Throws: `MalformedDataError` for the first node found on a cycle.
    private func requireAcyclic(nodeCount: Int, in lump: Lump, children: (Int) -> [Int]) throws {
        enum Visit { case unvisited, inProgress, finished }
        enum Step {
            case enter(Int)
            case leave(Int)
        }
        var visits = Array(repeating: Visit.unvisited, count: nodeCount)
        for root in 0..<nodeCount where visits[root] == .unvisited {
            var stack = [Step.enter(root)]
            while let step = stack.popLast() {
                switch step {
                case .leave(let index):
                    visits[index] = .finished
                case .enter(let index):
                    if visits[index] == .finished { continue }
                    try require(visits[index] == .unvisited, in: lump, record: index, "cyclic BSP hierarchy")
                    visits[index] = .inProgress
                    stack.append(.leave(index))
                    stack += children(index).reversed().map(Step.enter)
                }
            }
        }
    }
}
