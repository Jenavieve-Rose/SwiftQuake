// SPDX-License-Identifier: GPL-2.0-or-later
// Sampled light follows id Software's WinQuake r_light.c (RecursiveLightPoint, R_LightPoint).
import QuakeAssets
import QuakeFoundation

/// R_LightPoint for one frame: how brightly the world lights a point, read from the lightmap of the first
/// face straight below it. Models are shaded by it, in both renderers.
package struct LightPointSampler: Sendable {
    let map: BSPMap
    let surfaces: BrushSurfaces
    /// The brightness of each light style this frame; 256 is normal.
    let styleValues: [Int]
    /// `r_ambient`: the least light any point gets.
    let ambientLight: Int

    package init(map: BSPMap, surfaces: BrushSurfaces, styleValues: [Int], ambientLight: Int) {
        self.map = map
        self.surfaces = surfaces
        self.styleValues = styleValues
        self.ambientLight = ambientLight
    }

    /// The light level below `point`, at least the ambient; 255 on a map without lighting.
    package func level(at point: SIMD3<Float>) -> Int {
        guard !map.lighting.isEmpty else { return 255 }
        let end = SIMD3(point.x, point.y, point.z - 2048)
        return max(recursiveLightPoint(.node(0), start: point, end: end) ?? 0, ambientLight)
    }

    // RecursiveLightPoint: nil when the segment hits no face below.
    private func recursiveLightPoint(_ child: BSPChild, start: SIMD3<Float>, end: SIMD3<Float>) -> Int? {
        guard case .node(let index) = child else { return nil }
        let node = map.nodes[index]
        let plane = map.planes[node.planeIndex]
        let front = CMath.dot(start, plane.normal) - plane.distance
        let back = CMath.dot(end, plane.normal) - plane.distance
        let isBehind = front < 0
        if (back < 0) == isBehind {
            return recursiveLightPoint(node.child(onBackSide: isBehind), start: start, end: end)
        }
        let fraction = front / (front - back)
        let middle = SIMD3(
            start.x + (end.x - start.x) * fraction, start.y + (end.y - start.y) * fraction,
            start.z + (end.z - start.z) * fraction)
        if let level = recursiveLightPoint(node.child(onBackSide: isBehind), start: start, end: middle) {
            return level
        }
        for face in node.faceRange {
            if let level = sampleLight(face, at: middle) { return level }
        }
        return recursiveLightPoint(node.child(onBackSide: !isBehind), start: middle, end: end)
    }

    // The lightmap value at a point on a face, or nil when the point is off the face or it has no lightmap.
    private func sampleLight(_ face: Int, at point: SIMD3<Float>) -> Int? {
        let surface = surfaces.surfaces[face]
        guard !surface.flags.contains(.tiled) else { return nil }
        let vectors = surfaces.textureVectors[surface.textureInfoIndex]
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
        for slot in 0..<SoftwareRenderer.styleSlotCount(surface) {
            let style = Int(surface.lightStyles[slot])
            let scale = UInt32(
                truncatingIfNeeded: styleValues.indices.contains(style) ? styleValues[style] : 0)
            if map.lighting.indices.contains(sample) { level &+= UInt32(map.lighting[sample]) &* scale }
            sample += columns * rows
        }
        return Int(Int32(bitPattern: level) >> 8)
    }
}
