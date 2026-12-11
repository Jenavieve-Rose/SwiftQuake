// SPDX-License-Identifier: GPL-2.0-or-later
// Lightmaps follow id Software's WinQuake r_surf.c (R_BuildLightMap, R_AddDynamicLights) and d_surf.c
// (D_CacheSurface).
import QuakeAssets
import QuakeClient
import QuakeFoundation

extension SoftwareRenderer {
    /// Light styles a face can blend (`MAXLIGHTMAPS`), and the style number that marks an unused slot.
    static let unusedStyle: UInt8 = 255

    /// The brightness each of a face's four style slots has this frame (`d_lightstylevalue`; 0 beyond 63).
    func lightAdjust(of surface: BrushSurface) -> [4 of Int] {
        var values: [4 of Int] = .init(repeating: 0)
        for slot in 0..<4 {
            let style = Int(surface.lightStyles[slot])
            values[slot] = lightStyleValues.indices.contains(style) ? lightStyleValues[style] : 0
        }
        return values
    }

    /// D_CacheSurface: the face lit at a mip level, from the cache when nothing about it has changed.
    func cachedSurface(_ face: FaceReference, mipLevel: Int, entityFrame: Int) -> CachedSurface? {
        switch surfaceLookup(face, mipLevel: mipLevel, entityFrame: entityFrame) {
        case .cached(let cached): cached
        case .build(let build): store(build, pixels: build.pixels())
        case nil: nil
        }
    }

    /// D_CacheSurface's test: the cached surface when nothing about it has changed, or else what building it
    /// takes, with the light map already made. The pixels can then be built on any thread (`SurfaceBuild`).
    func surfaceLookup(_ face: FaceReference, mipLevel: Int, entityFrame: Int) -> SurfaceLookup? {
        guard let brush = world?.brushes[face.brush] else { return nil }
        let surface = brush.tables.surfaces[face.surface]
        let textureIndex = brush.tables.animatedTexture(surface.textureIndex, time: time, entityFrame: entityFrame)
        let adjust = lightAdjust(of: surface)
        let isLitNow = face.brush == 0 && world?.surfaceLightFrame[face.surface] == frameCount
        let key = SurfaceCacheKey(face: face, mipLevel: mipLevel)
        if !isLitNow,
            let cached = surfaceCache.reusable(key, textureIndex: textureIndex, lightAdjust: adjust, frame: frameCount)
        {
            return .cached(cached)
        }
        let lightWidth = Int(surface.extents.x >> 4) + 1
        let lights = buildLightMap(
            surface, face: face, map: brush.map, adjust: adjust, includesDynamic: isLitNow)
        let size = SIMD2(Int(surface.extents.x) >> mipLevel, Int(surface.extents.y) >> mipLevel)
        return .build(
            SurfaceBuild(
                key: key, textureIndex: textureIndex, lightAdjust: adjust, hasDynamicLight: isLitNow,
                texture: brush.tables.textures[textureIndex], mipLevel: mipLevel,
                textureMinimum: surface.textureMinimum, size: size, lightWidth: lightWidth, lights: lights,
                colormap: colormap))
    }

    /// Puts a built surface in the cache (the end of D_CacheSurface) and returns it.
    func store(_ build: SurfaceBuild, pixels: [UInt8]) -> CachedSurface {
        let built = CachedSurface(
            textureIndex: build.textureIndex, lightAdjust: build.lightAdjust, hasDynamicLight: build.hasDynamicLight,
            width: build.size.x, pixels: pixels, lastUsedFrame: frameCount)
        surfaceCache.store(built, for: build.key)
        return built
    }

    /// R_BuildLightMap: ambient light plus each style's lightmap scaled by its brightness, plus dynamic
    /// lights, turned into 8.8 shade values for the colormap (bright is low).
    private func buildLightMap(
        _ surface: BrushSurface, face: FaceReference, map: BSPMap, adjust: [4 of Int], includesDynamic: Bool
    ) -> [Int32] {
        let columns = Int(surface.extents.x >> 4) + 1
        let rows = Int(surface.extents.y >> 4) + 1
        let size = columns * rows
        // A world without lighting draws fullbright, brush models included.
        guard world?.map.lighting.isEmpty == false else { return [Int32](repeating: 0, count: size) }
        var blocks = [UInt32](repeating: UInt32(truncatingIfNeeded: settings.ambientLight << 8), count: size)
        if let offset = surface.lightmapOffset {
            var sample = offset
            for slot in 0..<Self.styleSlotCount(surface) {
                let scale = UInt32(truncatingIfNeeded: adjust[slot])
                for index in 0..<size where map.lighting.indices.contains(sample + index) {
                    blocks[index] &+= UInt32(map.lighting[sample + index]) &* scale
                }
                sample += size
            }
        }
        if includesDynamic {
            addDynamicLights(surface, face: face, map: map, columns: columns, rows: rows, to: &blocks)
        }
        return blocks.map { block in
            let shade = (255 * 256 &- Int32(bitPattern: block)) >> 2
            return shade < (1 << 6) ? 1 << 6 : shade
        }
    }

    /// R_AddDynamicLights: each light marked on the face brightens samples near the point it projects to.
    private func addDynamicLights(
        _ surface: BrushSurface, face: FaceReference, map: BSPMap, columns: Int, rows: Int, to blocks: inout [UInt32]
    ) {
        guard let bits = world?.surfaceLightBits[face.surface] else { return }
        let plane = map.planes[surface.planeIndex]
        let vectors = world?.brushes[face.brush].tables.textureVectors[surface.textureInfoIndex]
        guard let vectors else { return }
        for (number, light) in lights.enumerated() where bits & (1 << UInt64(number)) != 0 {
            let distance = CMath.dot(light.origin, plane.normal) - plane.distance
            let radius = Float(Double(light.radius) - Double(abs(distance)))
            if radius < light.minimumLight { continue }
            let reach = radius - light.minimumLight
            let impact = SIMD3(
                light.origin.x - plane.normal.x * distance, light.origin.y - plane.normal.y * distance,
                light.origin.z - plane.normal.z * distance)
            let sVector = vectors[0]
            let tVector = vectors[1]
            let localS =
                CMath.dot(impact, SIMD3(sVector.x, sVector.y, sVector.z)) + sVector.w
                - Float(surface.textureMinimum.x)
            let localT =
                CMath.dot(impact, SIMD3(tVector.x, tVector.y, tVector.z)) + tVector.w
                - Float(surface.textureMinimum.y)
            for t in 0..<rows {
                let tDistance = Int32(saturating: localT - Float(t * 16)).magnitudeWrapping
                for s in 0..<columns {
                    let sDistance = Int32(saturating: localS - Float(s * 16)).magnitudeWrapping
                    let falloff = Float(
                        sDistance > tDistance ? sDistance + (tDistance >> 1) : tDistance + (sDistance >> 1))
                    guard falloff < reach else { continue }
                    let index = t * columns + s
                    blocks[index] = UInt32(saturatingFloat: Float(blocks[index]) + (radius - falloff) * 256)
                }
            }
        }
    }
}

extension UInt32 {
    /// C's `(unsigned)value` on arm64 (`fcvtzu`): truncates, clamps negatives and NaN to 0.
    init(saturatingFloat value: Float) {
        if value.isNaN || value <= 0 {
            self = 0
        } else if value >= 4_294_967_296 {
            self = .max
        } else {
            self = UInt32(value)
        }
    }
}

extension Int32 {
    /// `if (x < 0) x = -x;` with C's wrapping negation.
    var magnitudeWrapping: Int32 { self < 0 ? 0 &- self : self }
}
