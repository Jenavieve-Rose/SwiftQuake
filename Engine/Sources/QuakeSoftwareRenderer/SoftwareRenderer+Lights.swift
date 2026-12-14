// SPDX-License-Identifier: GPL-2.0-or-later
// Dynamic and sampled light follow id Software's WinQuake r_light.c (R_PushDlights, R_MarkLights
// RecursiveLightPoint, R_LightPoint).
import QuakeAssets
import QuakeClient
import QuakeFoundation

extension SoftwareRenderer {
    /// Marks the world faces each of the frame's lights can reach.
    ///
    /// This is `R_PushDlights` (`r_light.c`). It runs once a frame, before the world is drawn, and starts
    /// from the world's first node.
    func pushDynamicLights() {
        markLights(from: .node(0))
    }

    /// Marks the faces under `root` for every light of the frame.
    ///
    /// A face marked by light `n` has bit `n` set in `world.surfaceLightBits`, and its entry in
    /// `world.surfaceLightFrame` is set to the current frame count, so bits left over from earlier frames
    /// are discarded. A brush entity passes its own head node.
    ///
    /// - Parameter root: The node, or leaf, to start from.
    func markLights(from root: BSPChild) {
        guard let map = world?.map else { return }
        for (number, light) in lights.enumerated() {
            markLight(light, bit: 1 << UInt64(number), child: root, map: map)
        }
    }

    /// Marks the faces on every node below `child` whose plane the light's sphere crosses.
    ///
    /// This is `R_MarkLights` (`r_light.c`). Where the sphere lies wholly on one side of a node's plane,
    /// only that side is searched; where it crosses the plane, the node's faces are marked and both
    /// sides are searched. A leaf ends the search.
    ///
    /// - Parameters:
    ///   - light: The light, whose origin and radius give the sphere.
    ///   - bit: The bit to set on each face, one for the light's position in the frame's lights.
    ///   - child: The node, or leaf, to search from.
    ///   - map: The map whose nodes and planes are searched.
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

    /// Returns the light level on the first lit face straight below a point, at least the ambient.
    ///
    /// This is `R_LightPoint` (`r_light.c`), used to shade models. It returns 0 when no level is loaded,
    /// and 255 when the map has no lighting; see ``LightPointSampler``.
    ///
    /// ```swift
    /// let level = lightLevel(at: entity.origin)
    /// ```
    ///
    /// - Parameter point: The position to light, in world units.
    /// - Returns: The light level, at least the ambient light setting, or 0 when no level is loaded.
    func lightLevel(at point: SIMD3<Float>) -> Int {
        guard let prepared = world else { return 0 }
        let sampler = LightPointSampler(
            map: prepared.map, surfaces: prepared.brushes[0].tables, styleValues: lightStyleValues,
            ambientLight: settings.ambientLight)
        return sampler.level(at: point)
    }
}

extension SoftwareRenderer {
    /// Returns how many of a face's style slots are in use.
    ///
    /// The slots (`MAXLIGHTMAPS`, at most four) end at the first one holding ``unusedStyle``; the
    /// face's lightmaps follow one another in the same order.
    ///
    /// - Parameter surface: The face whose style slots are counted.
    /// - Returns: A number from 0 to 4.
    package static func styleSlotCount(_ surface: BrushSurface) -> Int {
        var count = 0
        while count < 4, surface.lightStyles[count] != unusedStyle { count += 1 }
        return count
    }
}
