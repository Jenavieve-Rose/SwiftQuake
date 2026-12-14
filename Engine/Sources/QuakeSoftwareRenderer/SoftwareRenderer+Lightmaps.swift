// SPDX-License-Identifier: GPL-2.0-or-later
// Lightmaps follow id Software's WinQuake r_surf.c (R_BuildLightMap, R_AddDynamicLights) and d_surf.c
// (D_CacheSurface).
import QuakeAssets
import QuakeClient
import QuakeFoundation

extension SoftwareRenderer {
    /// The style number that marks an unused light-style slot on a face.
    ///
    /// A face has up to four slots (`MAXLIGHTMAPS`), each naming the light style that scales one of its
    /// lightmaps. The used slots come first; the first slot holding this value ends them.
    static let unusedStyle: UInt8 = 255

    /// Returns the brightness each of a face's four style slots has this frame (`d_lightstylevalue`).
    ///
    /// A slot whose style number is beyond the table of style values, including ``unusedStyle``, gives 0.
    /// The values are what `lightStyleValues` holds for the frame, 256 being normal brightness.
    ///
    /// - Parameter surface: The face whose style slots are read.
    /// - Returns: The brightness of each of the face's four slots, in slot order.
    func lightAdjust(of surface: BrushSurface) -> [4 of Int] {
        var values: [4 of Int] = .init(repeating: 0)
        for slot in 0..<4 {
            let style = Int(surface.lightStyles[slot])
            values[slot] = lightStyleValues.indices.contains(style) ? lightStyleValues[style] : 0
        }
        return values
    }

    /// Returns the cached surface when nothing about it has changed, or else what building it takes.
    ///
    /// This is `D_CacheSurface`'s test (`d_surf.c`). A surface is reused unless a dynamic light lit the
    /// face this frame, or its texture frame or style brightnesses differ. When it isn't reused, the
    /// light map is already made, so the pixels can be built on any thread (see ``SurfaceBuild``).
    ///
    /// - Parameters:
    ///   - face: The brush and face to light.
    ///   - mipLevel: The mip level to build, from 0 for the largest to 3 for the smallest.
    ///   - entityFrame: The entity's frame number, which picks the alternate texture set of an animated
    ///     texture.
    /// - Returns: The cached surface or the build for it, or `nil` when `face` names a brush the world
    ///   doesn't have.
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

    /// Puts a built surface in the cache and returns it, as the end of `D_CacheSurface` does.
    ///
    /// The cached surface is stamped with the current frame count.
    ///
    /// - Parameters:
    ///   - build: The build the pixels were made from.
    ///   - pixels: The lit texels that `build` produced, one palette index each.
    /// - Returns: The surface that was stored.
    func store(_ build: SurfaceBuild, pixels: [UInt8]) -> CachedSurface {
        let built = CachedSurface(
            textureIndex: build.textureIndex, lightAdjust: build.lightAdjust, hasDynamicLight: build.hasDynamicLight,
            width: build.size.x, pixels: pixels, lastUsedFrame: frameCount)
        surfaceCache.store(built, for: build.key)
        return built
    }

    /// Returns the face's light map as shade values for the colormap, bright being low.
    ///
    /// This is `R_BuildLightMap` (`r_surf.c`): ambient light, plus each style's lightmap scaled by its
    /// brightness, plus dynamic lights. A world without lighting gives all zeros (fullbright).
    ///
    /// - Parameters:
    ///   - surface: The face to light.
    ///   - face: The same face as a brush and face number, used to find its dynamic light bits.
    ///   - map: The brush model's map, whose lighting holds the lightmap samples.
    ///   - adjust: The brightness of each of the face's style slots, from ``lightAdjust(of:)``.
    ///   - includesDynamic: Whether dynamic lights marked on the face are added.
    /// - Returns: One shade for every 16-texel lightmap sample, row by row, clamped to at least 64.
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

    /// Brightens the light map's samples near each dynamic light marked on the face.
    ///
    /// This is `R_AddDynamicLights` (`r_surf.c`). Each light's origin is projected onto the face's plane,
    /// and every sample closer to that point than the light's reach gains light in proportion to how much
    /// of the reach is left. Distances are measured between samples 16 texels apart.
    ///
    /// - Parameters:
    ///   - surface: The face being lit.
    ///   - face: The same face as a brush and face number, used to look up the lights marked on it.
    ///   - map: The brush model's map, whose planes the face refers to.
    ///   - columns: The number of lightmap samples across the face.
    ///   - rows: The number of lightmap samples down the face.
    ///   - blocks: The light values being built, one for each sample, row by row; the lights add to them.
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
    /// Creates an integer from a float the way C's `(unsigned)value` does on arm64 (`fcvtzu`).
    ///
    /// The value is truncated toward zero. Negative values and NaN give 0, and values of 2^32 or more
    /// give ``UInt32/max``.
    ///
    /// ```swift
    /// UInt32(saturatingFloat: -3.5)  // 0
    /// UInt32(saturatingFloat: 70.9)  // 70
    /// ```
    ///
    /// - Parameter value: The float to convert.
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
