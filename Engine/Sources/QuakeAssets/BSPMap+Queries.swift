// SPDX-License-Identifier: GPL-2.0-or-later
// Traversals follow id Software's WinQuake model.c (Mod_PointInLeaf, Mod_DecompressVis),
// world.c (SV_HullPointContents) and r_light.c (RecursiveLightPoint).
import QuakeFoundation

/// The leaves potentially visible from one leaf: a bit per leaf, starting at leaf 1.
public struct PotentiallyVisibleSet: Sendable, Equatable {
    public let bits: [UInt8]

    /// Every leaf visible, used for the solid leaf 0 and for maps compiled without visibility.
    static func all(leafCount: Int) -> PotentiallyVisibleSet {
        PotentiallyVisibleSet(bits: Array(repeating: 0xff, count: (leafCount + 7) / 8))
    }

    public func contains(leaf index: Int) -> Bool {
        let bit = index - 1
        guard bit >= 0, bit / 8 < bits.count else { return false }
        return bits[bit / 8] & (1 << (bit % 8)) != 0
    }
}

extension BSPMap {
    /// The vertices of a face in winding order.
    public func vertexIndices(ofFace index: Int) -> [Int] {
        surfaceEdges[faces[index].surfaceEdgeRange].map { signedEdge in
            signedEdge >= 0 ? edges[signedEdge].x : edges[-signedEdge].y
        }
    }

    public func bounds(ofFace index: Int) -> BSPBounds {
        let points = vertexIndices(ofFace: index).map { vertices[$0] }
        let start = BSPBounds(minimum: points[0], maximum: points[0])
        return points.dropFirst().reduce(start) { bounds, point in
            BSPBounds(minimum: pointwiseMin(bounds.minimum, point), maximum: pointwiseMax(bounds.maximum, point))
        }
    }

    /// The world leaf containing a point. A point exactly on a plane goes to the back.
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

    /// What fills a point in one of a model's hulls. A point exactly on a plane goes to the front.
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

    /// Decompresses the potentially visible set of a leaf: literal bytes, with zero bytes followed by a run length.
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

    /// The light level below a point, used to shade models. Returns 255 for maps without lighting.
    ///
    /// - Parameter styleValues: the current brightness of each light style, where 256 is normal.
    public func lightLevel(at point: SIMD3<Float>, styleValues: [Int]) -> Int {
        guard !lighting.isEmpty else { return 255 }
        let end = point - SIMD3(0, 0, 2048)
        return lightSample(in: world.pointHullRoot, from: point, to: end, styleValues: styleValues) ?? 0
    }

    private func lightSample(
        in child: BSPChild, from start: SIMD3<Float>, to end: SIMD3<Float>, styleValues: [Int]
    ) -> Int? {
        guard case .node(let nodeIndex) = child else { return nil }
        let node = nodes[nodeIndex]
        let plane = planes[node.planeIndex]
        let startDistance = dot(start, plane.normal) - plane.distance
        let endDistance = dot(end, plane.normal) - plane.distance
        let startIsBehind = startDistance < 0
        let near = node.child(onBackSide: startIsBehind)
        if startIsBehind == (endDistance < 0) {
            return lightSample(in: near, from: start, to: end, styleValues: styleValues)
        }

        let crossing = start + (end - start) * (startDistance / (startDistance - endDistance))
        if let sample = lightSample(in: near, from: start, to: crossing, styleValues: styleValues) { return sample }
        for faceIndex in node.faceRange {
            if let sample = lightSample(onFace: faceIndex, at: crossing, styleValues: styleValues) { return sample }
        }
        return lightSample(
            in: node.child(onBackSide: !startIsBehind), from: crossing, to: end, styleValues: styleValues)
    }

    private func lightSample(onFace faceIndex: Int, at point: SIMD3<Float>, styleValues: [Int]) -> Int? {
        let face = faces[faceIndex]
        let info = textureInfo[face.textureInfoIndex]
        guard !info.flags.contains(.special) else { return nil }
        let extents = surfaceExtents[faceIndex]
        let texel = SIMD2<Int>(info.textureCoordinates(of: point)) &- extents.textureMinimum
        guard all(texel .>= 0), all(texel .<= extents.size) else { return nil }
        guard let lightmapOffset = face.lightmapOffset else { return 0 }

        let samples = extents.sampleCount
        let samplesPerStyle = samples.x * samples.y
        let sampleIndex = lightmapOffset + (texel.y >> 4) * samples.x + (texel.x >> 4)
        var total = 0
        for styleNumber in 0..<face.lightStyleCount {
            let style = face.lightStyles[styleNumber]
            let offset = sampleIndex + styleNumber * samplesPerStyle
            guard lighting.indices.contains(offset), styleValues.indices.contains(Int(style)) else { continue }
            total += Int(lighting[offset]) * styleValues[Int(style)]
        }
        return total >> 8
    }
}
