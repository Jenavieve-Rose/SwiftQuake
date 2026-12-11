// SPDX-License-Identifier: GPL-2.0-or-later
// Classic limits follow id Software's WinQuake model.c, which stops with Sys_Error on the same conditions.
// Extended follows vkQuake 1.37's gl_model.c (Mod_LoadTexinfo, Mod_LoadFaces, CalcSurfaceExtents).
import Foundation
import QuakeFoundation

extension BSPMap {
    /// WinQuake's software lightmap buffer holds 18 × 18 samples, so a face spans at most 256 texels.
    public static let maximumSurfaceExtent = 256
    /// vkQuake's limit, which johnfitz raised from 256 (`CalcSurfaceExtents`).
    public static let maximumExtendedSurfaceExtent = 2000

    /// The largest lightmap span a face of this map may have.
    public var surfaceExtentLimit: Int {
        profile == .classic ? Self.maximumSurfaceExtent : Self.maximumExtendedSurfaceExtent
    }
    /// Texture coordinates beyond 2²⁸ overflow the software rasterizer's 16.16 fixed point.
    static let maximumTextureCoordinate: Float = 268_435_456

    func error(in lump: Lump, record index: Int, _ reason: String) -> MalformedDataError {
        MalformedDataError(
            file: file, section: lump.name,
            offset: lumpOffsets[lump.rawValue] + index * format.recordSize(of: lump), reason: reason)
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
        // vkQuake points a texture info with a missing or out-of-range texture at its stand-in texture.
        for (index, info) in textureInfo.enumerated() where profile == .classic {
            try require(
                textures.isEmpty || textures.indices.contains(info.textureIndex),
                in: .textureInfo, record: index, "invalid miptexture")
        }
        // vkQuake loads a face of fewer than three edges, which draws nothing (`immortal.bsp` has one).
        for (index, face) in faces.enumerated() {
            try require(
                planes.indices.contains(face.planeIndex)
                    && textureInfo.indices.contains(face.textureInfoIndex)
                    && (face.surfaceEdgeRange.count >= 3 || profile == .extended)
                    && face.surfaceEdgeRange.upperBound <= surfaceEdges.count,
                in: .faces, record: index, "invalid face topology")
            try require(
                (0..<face.lightStyleCount).allSatisfy { face.lightStyles[$0] < Face.lightStyleCount },
                in: .faces, record: index, "invalid light style")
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
            let coordinates =
                profile == .classic
                ? info.textureCoordinates(of: vertices[vertexIndex])
                : info.doublePrecisionTextureCoordinates(of: vertices[vertexIndex])
            try require(
                all(coordinates .<= Self.maximumTextureCoordinate)
                    && all(coordinates .>= -Self.maximumTextureCoordinate),
                in: .faces, record: index, "unrepresentable texture coordinate")
            minimum = pointwiseMin(minimum, coordinates)
            maximum = pointwiseMax(maximum, coordinates)
        }
        // C's `int` arithmetic, as arm64 runs it: the float converts saturating and the products wrap. Every face
        // with a vertex stays within 2^28, where this is exact; an extended face with no edges keeps FLT_MAX and
        // -FLT_MAX and comes out 16 wide at -16, as in vkQuake, instead of trapping.
        let firstSample = (minimum / 16).rounded(.down).saturatingInt32
        let lastSample = (maximum / 16).rounded(.up).saturatingInt32
        let extents = SurfaceExtents(
            textureMinimum: SIMD2<Int>(truncatingIfNeeded: firstSample &* 16),
            size: SIMD2<Int>(truncatingIfNeeded: (lastSample &- firstSample) &* 16))

        if !info.flags.contains(.special) {
            try require(
                all(extents.size .<= surfaceExtentLimit), in: .faces, record: index, "bad surface extents")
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

extension BSPMap.Face {
    /// `MAX_LIGHTSTYLES` in both engines.
    static let lightStyleCount: UInt8 = 64

    /// Extended takes vkQuake's `Mod_LoadFaces` rule: a style number past the last light style becomes style 0.
    func withLightStyles(for profile: EngineProfile) -> BSPMap.Face {
        guard profile == .extended else { return self }
        let styles = [4 of UInt8] { slot in
            lightStyles[slot] >= Self.lightStyleCount && lightStyles[slot] != Self.unusedLightStyle
                ? 0 : lightStyles[slot]
        }
        return BSPMap.Face(
            planeIndex: planeIndex, isOnBackSide: isOnBackSide, surfaceEdgeRange: surfaceEdgeRange,
            textureInfoIndex: textureInfoIndex, lightStyles: styles, lightmapOffset: lightmapOffset)
    }
}

extension BSPMap.TextureInfo {
    /// vkQuake's `CalcSurfaceExtents`: each product and the sum in double precision, then rounded to float once,
    /// as the x87 light compilers did.
    func doublePrecisionTextureCoordinates(of point: SIMD3<Float>) -> SIMD2<Float> {
        func coordinate(_ axis: SIMD4<Float>) -> Float {
            Float(
                Double(point.x) * Double(axis.x) + Double(point.y) * Double(axis.y) + Double(point.z)
                    * Double(axis.z) + Double(axis.w))
        }
        return SIMD2(coordinate(sAxis), coordinate(tAxis))
    }
}

extension SIMD2<Float> {
    /// `(int)` of each lane as arm64's `fcvtzs` gives it: NaN is 0 and values past the range saturate.
    fileprivate var saturatingInt32: SIMD2<Int32> {
        SIMD2<Int32>(x.saturatingInt32, y.saturatingInt32)
    }
}

extension Float {
    fileprivate var saturatingInt32: Int32 {
        if isNaN { return 0 }
        if self >= 2_147_483_648 { return .max }
        if self < -2_147_483_648 { return .min }
        return Int32(self)
    }
}
