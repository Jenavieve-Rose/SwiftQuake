// SPDX-License-Identifier: GPL-2.0-or-later
// Sampled light follows id Software's WinQuake r_light.c (RecursiveLightPoint, R_LightPoint).
import QuakeAssets
import QuakeFoundation

/// R_LightPoint for one frame: how brightly the world lights a point, read from the lightmap of the first
/// face straight below it.
///
/// Models are shaded by it, in both renderers.
///
/// The software renderer (`SoftwareRenderer.lightLevel(at:)`) and the Metal renderer (`FramePlan`) each
/// make a sampler when they shade a model, from the level's map, its face tables and the frame's light
/// style values. ``level(at:)`` casts a segment 2048 units straight down from the point, walks the BSP
/// tree along it as WinQuake's `RecursiveLightPoint` does, and reads the lightmap of the first lit face
/// the segment crosses.
///
/// ```swift
/// let sampler = LightPointSampler(
///     map: prepared.map, surfaces: prepared.brushes[0].tables, styleValues: lightStyleValues,
///     ambientLight: settings.ambientLight)
/// let light = sampler.level(at: entity.origin)
/// ```
package struct LightPointSampler: Sendable {
    /// The level whose planes, nodes and lighting are searched.
    let map: BSPMap

    /// The face tables of the level's world model: each face's texture vectors, extents and light styles.
    let surfaces: BrushSurfaces

    /// The brightness of each light style this frame; 256 is normal.
    let styleValues: [Int]

    /// `r_ambient`: the least light any point gets.
    let ambientLight: Int

    /// Creates a sampler for one frame.
    ///
    /// - Parameters:
    ///   - map: The level to search.
    ///   - surfaces: The face tables of the level's world model.
    ///   - styleValues: The brightness of each light style this frame, indexed by style number; 256 is
    ///     normal. A face style outside the array counts as 0.
    ///   - ambientLight: The least light ``level(at:)`` returns, on a scale of 0 to 255.
    package init(map: BSPMap, surfaces: BrushSurfaces, styleValues: [Int], ambientLight: Int) {
        self.map = map
        self.surfaces = surfaces
        self.styleValues = styleValues
        self.ambientLight = ambientLight
    }

    /// Returns the light level below `point`, at least the ambient; 255 on a map without lighting.
    ///
    /// The search runs 2048 units straight down from `point`. Where it finds no face to read, such as
    /// over the void or a sky face, the level is 0 before the ambient minimum is applied. A face whose
    /// light data is missing contributes 0 as well.
    ///
    /// ```swift
    /// let shade = sampler.level(at: SIMD3(512, 256, 64))
    /// ```
    ///
    /// - Parameter point: The place to light, in world units.
    /// - Returns: The sum of the face's lightmap samples, each scaled by its style's brightness and
    ///   divided by 256, or `ambientLight` if that is greater. 255 is full brightness.
    package func level(at point: SIMD3<Float>) -> Int {
        guard !map.lighting.isEmpty else { return 255 }
        let end = SIMD3(point.x, point.y, point.z - 2048)
        return max(recursiveLightPoint(.node(0), start: point, end: end) ?? 0, ambientLight)
    }

    /// Returns the light where a segment first meets a lit face, following WinQuake's `RecursiveLightPoint`.
    ///
    /// At each node it splits the segment where it crosses the node's plane, searches the near side
    /// first, then tries the node's own faces at the crossing point, then the far side.
    ///
    /// - Parameters:
    ///   - child: The part of the tree to search; a leaf has no faces and returns `nil`.
    ///   - start: The segment's first end, in world units.
    ///   - end: The segment's second end, in world units.
    /// - Returns: The light level, or `nil` when the segment hits no face.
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

    /// Returns the lightmap value at a point on a face.
    ///
    /// The point's texture coordinates choose the lightmap sample, one for every 16 texels. Each of the
    /// face's lightmaps is scaled by its style's brightness before they are added, and the sum is shifted
    /// down 8 bits.
    ///
    /// - Parameters:
    ///   - face: The index of the face in the level's face tables.
    ///   - point: The point on the face's plane, in world units.
    /// - Returns: The light level; 0 when the face has no lightmap; or `nil` when the point is off the
    ///   face or the face is tiled (sky or liquid) and has no lightmap.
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
