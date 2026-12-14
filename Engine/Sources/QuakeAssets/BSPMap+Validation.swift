// SPDX-License-Identifier: GPL-2.0-or-later
// Classic limits follow id Software's WinQuake model.c, which stops with Sys_Error on the same conditions.
// Extended follows vkQuake 1.37's gl_model.c (Mod_LoadTexinfo, Mod_LoadFaces, CalcSurfaceExtents).
import Foundation
import QuakeFoundation

extension BSPMap {
    /// The most texels a face's lightmap may span along either axis under the classic profile.
    ///
    /// WinQuake's software lightmap buffer holds 18 × 18 samples, so a face spans at most 256 texels.
    /// Faces with the `special` texture flag are exempt.
    public static let maximumSurfaceExtent = 256

    /// The most texels a face's lightmap may span along either axis under the extended profile.
    ///
    /// It's vkQuake's limit, which johnfitz raised from 256 (`CalcSurfaceExtents`). Faces with the `special`
    /// texture flag are exempt.
    public static let maximumExtendedSurfaceExtent = 2000

    /// The largest lightmap span a face of this map may have, in texels along either axis.
    ///
    /// It's ``maximumSurfaceExtent`` or ``maximumExtendedSurfaceExtent``, depending on the map's ``profile``.
    public var surfaceExtentLimit: Int {
        profile == .classic ? Self.maximumSurfaceExtent : Self.maximumExtendedSurfaceExtent
    }

    /// The largest texture coordinate, in either direction, that a face vertex may have.
    ///
    /// Coordinates beyond 2²⁸ overflow the software rasterizer's 16.16 fixed point. The limit applies under
    /// both profiles.
    static let maximumTextureCoordinate: Float = 268_435_456

    /// Returns an error that names a record of a lump, with its position in the file.
    ///
    /// The position uses the record size of the map's ``format``. It's always counted from the map's own lump,
    /// even for leaves and visibility that came from a `.vis` sidecar.
    ///
    /// - Parameters:
    ///   - lump: The lump that holds the record.
    ///   - index: The record's index within the lump.
    ///   - reason: What is wrong with the record.
    /// - Returns: A `MalformedDataError` whose offset is the start of the record.
    func error(in lump: Lump, record index: Int, _ reason: String) -> MalformedDataError {
        MalformedDataError(
            file: file, section: lump.name,
            offset: lumpOffsets[lump.rawValue] + index * format.recordSize(of: lump), reason: reason)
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

    /// Checks the indices and ranges in the map, so later code can use them without bounds checks.
    ///
    /// The map must have a world model, a leaf and a node. Then it checks surfaces, leaves and models,
    /// and both trees. The extended profile doesn't check texture indices, so code that uses them must.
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
    /// The extended profile follows vkQuake in two places. It accepts a texture info whose texture is out of
    /// range, which vkQuake points at its stand-in texture (`Mod_LoadTexinfo`), and it accepts a face of fewer
    /// than three edges, which draws nothing. The classic profile refuses both.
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

    /// Checks that each leaf's and each model's ranges, offsets and hull roots are in bounds.
    ///
    /// For a leaf that is its mark surfaces and visibility offset; for a model, its visible leaf count, its
    /// faces and the roots of the point hull and the first two clip hulls. The third clip hull's root isn't
    /// checked, because no ``CollisionHull`` uses it.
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
    /// multiples of 16 texels, as `CalcSurfaceExtents` does in WinQuake's `model.c` and vkQuake's `gl_model.c`.
    /// The classic profile computes the coordinates in single precision, like WinQuake; the extended profile
    /// uses double precision, like vkQuake (see
    /// ``TextureInfo/doublePrecisionTextureCoordinates(of:)``). Faces without the `special` texture flag may
    /// span at most ``surfaceExtentLimit`` texels.
    ///
    /// A face with no edges, which only the extended profile accepts, comes out 16 texels wide at -16, as in
    /// vkQuake.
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

extension BSPMap.Face {
    /// The number of light styles a level has, so a face's style numbers must be below it.
    ///
    /// It's `MAX_LIGHTSTYLES` in both engines. Don't confuse it with the instance property of the same name,
    /// which counts the styles one face uses.
    static let lightStyleCount: UInt8 = 64

    /// Returns the face with its light styles made valid by the profile's rule.
    ///
    /// Extended takes vkQuake's `Mod_LoadFaces` rule: a style number past the last light style becomes style 0,
    /// and ``unusedLightStyle`` is kept. Classic returns the face unchanged, and a bad style fails the map's
    /// validation instead.
    ///
    /// - Parameter profile: The engine profile the map is loaded under.
    /// - Returns: The face, with every other property unchanged.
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
    /// Returns the texture-space coordinates of a world point, computed in double precision as vkQuake does.
    ///
    /// It follows vkQuake's `CalcSurfaceExtents`: each product and the sum in double precision, then rounded to
    /// float once, as the x87 light compilers did. A face's lightmap then has the size the compiler gave it.
    /// Only the extended profile uses it; classic uses ``textureCoordinates(of:)``.
    ///
    /// - Parameter point: A position in the model's space, in world units.
    /// - Returns: The horizontal (s) and vertical (t) texel of `point`, in texels of the largest mip level and
    ///   not wrapped to the texture's size.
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
    /// Each lane as C's `(int)` cast gives it on arm64 (`fcvtzs`): NaN is 0 and values past the range saturate.
    fileprivate var saturatingInt32: SIMD2<Int32> {
        SIMD2<Int32>(x.saturatingInt32, y.saturatingInt32)
    }
}

extension Float {
    /// The value as C's `(int)` cast gives it on arm64 (`fcvtzs`), without trapping.
    ///
    /// The fraction is dropped. NaN becomes 0, and a value past either end of the range becomes the nearest
    /// `Int32`.
    fileprivate var saturatingInt32: Int32 {
        if isNaN { return 0 }
        if self >= 2_147_483_648 { return .max }
        if self < -2_147_483_648 { return .min }
        return Int32(self)
    }
}
