// SPDX-License-Identifier: GPL-2.0-or-later
// Limits follow id Software's WinQuake model.c, which stops with Sys_Error on the same conditions.
import Foundation
import QuakeFoundation

extension BSPMap {
    /// WinQuake's software lightmap buffer holds 18 × 18 samples, so a face spans at most 256 texels.
    public static let maximumSurfaceExtent = 256
    /// Texture coordinates beyond 2²⁸ overflow the software rasterizer's 16.16 fixed point.
    static let maximumTextureCoordinate: Float = 268_435_456

    func error(in lump: Lump, record index: Int, _ reason: String) -> MalformedDataError {
        MalformedDataError(
            file: file, section: lump.name,
            offset: lumpOffsets[lump.rawValue] + index * lump.recordSize, reason: reason)
    }

    func require(_ condition: Bool, in lump: Lump, record index: Int, _ reason: @autoclosure () -> String) throws {
        guard condition else { throw error(in: lump, record: index, reason()) }
    }

    func validateReferences() throws {
        try require(
            !submodels.isEmpty && !leaves.isEmpty && !nodes.isEmpty, in: .models, record: 0, "missing world hierarchy")
        try validateSurfaces()
        try validateLeavesAndModels()
        try validateTrees()
    }

    /// Edges, surface edges, texture info, faces and mark surfaces.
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

    /// Node and clip node references, and the absence of cycles in either tree.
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

    /// Computes where a face's lightmap sits, and checks its samples lie inside the lighting lump.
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
    func validateVisibility() throws {
        var checkedOffsets = Set<Int>()
        for (index, leaf) in leaves.enumerated().dropFirst() {
            guard let offset = leaf.visibilityOffset, checkedOffsets.insert(offset).inserted else { continue }
            _ = try potentiallyVisibleSet(fromLeaf: index)
        }
    }

    private func isValid(_ child: BSPChild) -> Bool {
        switch child {
        case .node(let index): nodes.indices.contains(index)
        case .leaf(let index): leaves.indices.contains(index)
        }
    }

    private func isValid(_ child: ClipChild) -> Bool {
        switch child {
        case .node(let index): clipNodes.indices.contains(index)
        case .contents: true
        }
    }

    /// Depth-first search with three colours. A grey node reached again closes a cycle.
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
