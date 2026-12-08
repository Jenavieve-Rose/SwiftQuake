// SPDX-License-Identifier: GPL-2.0-or-later
// Dynamic and sampled light follow id Software's WinQuake r_light.c (R_PushDlights, R_MarkLights,
// RecursiveLightPoint, R_LightPoint).
import QuakeAssets
import QuakeClient
import QuakeFoundation

extension SoftwareRenderer {
    /// R_PushDlights: marks the world faces each of the frame's lights can reach.
    func pushDynamicLights() {
        markLights(from: .node(0))
    }

    /// Marks faces under `root` for every light; a brush entity passes its own head node.
    func markLights(from root: BSPChild) {
        guard let map = world?.map else { return }
        for (number, light) in lights.enumerated() {
            markLight(light, bit: 1 << UInt64(number), child: root, map: map)
        }
    }

    // R_MarkLights: faces on every node whose plane the light's sphere crosses.
    private func markLight(_ light: DynamicLight, bit: UInt64, child: BSPChild, map: BSPMap) {
        guard case .node(let index) = child else { return }
        let node = map.nodes[index]
        let plane = map.planes[node.planeIndex]
        let distance = CMath.dot(light.origin, plane.normal) - plane.distance
        if distance > light.radius {
            markLight(light, bit: bit, child: node.front, map: map)
            return
        }
        if distance < -light.radius {
            markLight(light, bit: bit, child: node.back, map: map)
            return
        }
        for face in node.faceRange {
            if world?.surfaceLightFrame[face] != frameCount {
                world?.surfaceLightBits[face] = 0
                world?.surfaceLightFrame[face] = frameCount
            }
            world?.surfaceLightBits[face] |= bit
        }
        markLight(light, bit: bit, child: node.front, map: map)
        markLight(light, bit: bit, child: node.back, map: map)
    }

    /// R_LightPoint: the light level on the first lit face straight below a point, at least the ambient.
    func lightLevel(at point: SIMD3<Float>) -> Int {
        guard let prepared = world else { return 0 }
        let map = prepared.map
        guard !map.lighting.isEmpty else { return 255 }
        let end = SIMD3(point.x, point.y, point.z - 2048)
        let level = recursiveLightPoint(.node(0), start: point, end: end, map: map, tables: prepared.brushes[0].tables)
        return max(level ?? 0, settings.ambientLight)
    }

    // RecursiveLightPoint: nil when the segment hits no face below.
    private func recursiveLightPoint(
        _ child: BSPChild, start: SIMD3<Float>, end: SIMD3<Float>, map: BSPMap, tables: BrushSurfaces
    ) -> Int? {
        guard case .node(let index) = child else { return nil }
        let node = map.nodes[index]
        let plane = map.planes[node.planeIndex]
        let front = CMath.dot(start, plane.normal) - plane.distance
        let back = CMath.dot(end, plane.normal) - plane.distance
        let isBehind = front < 0
        if (back < 0) == isBehind {
            return recursiveLightPoint(
                node.child(onBackSide: isBehind), start: start, end: end, map: map, tables: tables)
        }
        let fraction = front / (front - back)
        let middle = SIMD3(
            start.x + (end.x - start.x) * fraction, start.y + (end.y - start.y) * fraction,
            start.z + (end.z - start.z) * fraction)
        if let level = recursiveLightPoint(
            node.child(onBackSide: isBehind), start: start, end: middle, map: map, tables: tables)
        {
            return level
        }
        for face in node.faceRange {
            if let level = sampleLight(face, at: middle, map: map, tables: tables) { return level }
        }
        return recursiveLightPoint(node.child(onBackSide: !isBehind), start: middle, end: end, map: map, tables: tables)
    }

    // The lightmap value at a point on a face, or nil when the point is off the face or it has no lightmap.
    private func sampleLight(_ face: Int, at point: SIMD3<Float>, map: BSPMap, tables: BrushSurfaces) -> Int? {
        let surface = tables.surfaces[face]
        guard !surface.flags.contains(.tiled) else { return nil }
        let vectors = tables.textureVectors[surface.textureInfoIndex]
        let s = Int32(saturating: CMath.dot(point, SIMD3(vectors[0].x, vectors[0].y, vectors[0].z)) + vectors[0].w)
        let t = Int32(saturating: CMath.dot(point, SIMD3(vectors[1].x, vectors[1].y, vectors[1].z)) + vectors[1].w)
        guard s >= surface.textureMinimum.x, t >= surface.textureMinimum.y else { return nil }
        let ds = s - surface.textureMinimum.x
        let dt = t - surface.textureMinimum.y
        guard ds <= surface.extents.x, dt <= surface.extents.y else { return nil }
        guard let offset = surface.lightmapOffset else { return 0 }
        let columns = Int(surface.extents.x >> 4) + 1
        let rows = Int(surface.extents.y >> 4) + 1
        var sample = offset + Int(dt >> 4) * columns + Int(ds >> 4)
        var level: UInt32 = 0
        for slot in 0..<Self.styleSlotCount(surface) {
            let style = Int(surface.lightStyles[slot])
            let scale = UInt32(
                truncatingIfNeeded: lightStyleValues.indices.contains(style) ? lightStyleValues[style] : 0)
            if map.lighting.indices.contains(sample) { level &+= UInt32(map.lighting[sample]) &* scale }
            sample += columns * rows
        }
        return Int(Int32(bitPattern: level) >> 8)
    }
}

extension SoftwareRenderer {
    /// How many of a face's style slots are in use: they end at the first unused one (`MAXLIGHTMAPS`).
    static func styleSlotCount(_ surface: BrushSurface) -> Int {
        var count = 0
        while count < 4, surface.lightStyles[count] != unusedStyle { count += 1 }
        return count
    }
}
