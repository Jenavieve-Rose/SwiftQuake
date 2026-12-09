// SPDX-License-Identifier: GPL-2.0-or-later
// Dynamic and sampled light follow id Software's WinQuake r_light.c (R_PushDlights, R_MarkLights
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
        let sampler = LightPointSampler(
            map: prepared.map, surfaces: prepared.brushes[0].tables, styleValues: lightStyleValues,
            ambientLight: settings.ambientLight)
        return sampler.level(at: point)
    }
}

extension SoftwareRenderer {
    /// How many of a face's style slots are in use: they end at the first unused one (`MAXLIGHTMAPS`).
    package static func styleSlotCount(_ surface: BrushSurface) -> Int {
        var count = 0
        while count < 4, surface.lightStyles[count] != unusedStyle { count += 1 }
        return count
    }
}
