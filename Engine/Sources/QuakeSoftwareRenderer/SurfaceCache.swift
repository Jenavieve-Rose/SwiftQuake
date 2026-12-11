// SPDX-License-Identifier: GPL-2.0-or-later
// Lit surfaces follow id Software's WinQuake d_surf.c (D_CacheSurface, the 600 KB cache of
// SURFCACHE_SIZE_AT_320X200) and r_surf.c (R_DrawSurface, R_DrawSurfaceBlock8_mip0…3).
import QuakeFoundation

/// A face's texture with its lightmap applied, at one mip level (`surfcache_t`).
struct CachedSurface: Sendable {
    let textureIndex: Int
    let lightAdjust: [4 of Int]
    /// Built with dynamic light, so good for one frame only.
    let hasDynamicLight: Bool
    let width: Int
    let pixels: [UInt8]
    var lastUsedFrame: Int
}

/// What D_CacheSurface needs to build one surface, gathered on the renderer's thread; `pixels()` reads nothing
/// else, so many builds can run at once.
struct SurfaceBuild: Sendable {
    let key: SurfaceCacheKey
    let textureIndex: Int
    let lightAdjust: [4 of Int]
    let hasDynamicLight: Bool
    let texture: BrushTexture
    let mipLevel: Int
    let textureMinimum: SIMD2<Int32>
    let size: SIMD2<Int>
    let lightWidth: Int
    let lights: [Int32]
    let colormap: [UInt8]

    /// The lit texels (D_CacheSurface's R_DrawSurface).
    func pixels() -> [UInt8] {
        SurfaceBuilder.build(
            texture: texture, mipLevel: mipLevel, textureMinimum: textureMinimum, size: size, lightWidth: lightWidth,
            lights: lights, colormap: colormap)
    }
}

/// A surface from the cache, or the build that makes it.
enum SurfaceLookup {
    case cached(CachedSurface)
    case build(SurfaceBuild)
}

/// Which face and mip level a cached surface belongs to.
struct SurfaceCacheKey: Sendable, Hashable {
    let face: FaceReference
    let mipLevel: Int
}

/// Lit surfaces kept between frames, bounded in size and emptied on a new level.
///
/// Reusing a surface only saves time: the pixels are rebuilt identically whenever they are needed again,
/// so what is evicted never changes the picture.
struct SurfaceCache: Sendable {
    /// WinQuake's cache for a 320 by 200 screen.
    static let byteBudget = 600 * 1024

    /// The most bytes kept (D_SurfaceCacheForRes for the current screen).
    let byteBudget: Int

    init(byteBudget: Int = Self.byteBudget) {
        self.byteBudget = byteBudget
    }

    private(set) var entries: [SurfaceCacheKey: CachedSurface] = [:]
    private(set) var byteCount = 0

    mutating func removeAll() {
        entries.removeAll()
        byteCount = 0
    }

    /// The cached surface if it is still good for this texture frame and lighting.
    mutating func reusable(_ key: SurfaceCacheKey, textureIndex: Int, lightAdjust: [4 of Int], frame: Int)
        -> CachedSurface?
    {
        guard var entry = entries[key], !entry.hasDynamicLight, entry.textureIndex == textureIndex,
            entry.lightAdjust.elementsEqual(lightAdjust)
        else { return nil }
        entry.lastUsedFrame = frame
        entries[key] = entry
        return entry
    }

    /// Stores a newly built surface, evicting the least recently used ones to stay within the budget.
    mutating func store(_ surface: CachedSurface, for key: SurfaceCacheKey) {
        if let old = entries.removeValue(forKey: key) { byteCount -= old.pixels.count }
        while byteCount + surface.pixels.count > byteBudget,
            let oldest = entries.min(by: { $0.value.lastUsedFrame < $1.value.lastUsedFrame })
        {
            byteCount -= oldest.value.pixels.count
            entries.removeValue(forKey: oldest.key)
        }
        entries[key] = surface
        byteCount += surface.pixels.count
    }
}

/// R_DrawSurface: tiles a texture across a face and shades each texel by the lightmap, interpolated in
/// blocks of 16 texels at mip 0 (8, 4 and 2 at the smaller levels).
enum SurfaceBuilder {
    static func build(
        texture: BrushTexture, mipLevel: Int, textureMinimum: SIMD2<Int32>, size: SIMD2<Int>, lightWidth: Int,
        lights: [Int32], colormap: [UInt8]
    ) -> [UInt8] {
        let mip = Int32(mipLevel)
        guard texture.mipLevels.indices.contains(mipLevel) else { return [UInt8](repeating: 0, count: size.x * size.y) }
        let source = texture.mipLevels[mipLevel]
        let textureWidth = texture.width >> mipLevel
        let textureHeight = texture.height >> mipLevel
        let blockShift = 4 - mipLevel
        let blockSize = 16 >> mipLevel
        let horizontalBlocks = size.x >> blockShift
        let verticalBlocks = size.y >> blockShift
        var pixels = [UInt8](repeating: 0, count: size.x * size.y)
        guard textureWidth > 0, textureHeight > 0 else { return pixels }
        let wrapBack = textureHeight * textureWidth
        var sOffset = Int(((textureMinimum.x >> mip) &+ (Int32(textureWidth) << 16)) % Int32(textureWidth))
        let baseRow =
            Int(((textureMinimum.y >> mip) &+ (Int32(textureHeight) << 16)) % Int32(textureHeight)) * textureWidth
        for block in 0..<horizontalBlocks {
            var sourceIndex = baseRow + sOffset
            var destination = block * blockSize
            var lightIndex = block
            for _ in 0..<verticalBlocks {
                let corners = SIMD4(
                    lights[lightIndex], lights[lightIndex + 1], lights[lightIndex + lightWidth],
                    lights[lightIndex + lightWidth + 1])
                lightIndex += lightWidth
                shadeBlock(
                    corners: corners, blockShift: blockShift, source: source, sourceIndex: &sourceIndex,
                    textureWidth: textureWidth, colormap: colormap, pixels: &pixels, destination: &destination,
                    rowWidth: size.x)
                if sourceIndex >= wrapBack { sourceIndex -= wrapBack }
            }
            sOffset += blockSize
            if sOffset >= textureWidth { sOffset = 0 }
        }
        return pixels
    }

    // One block of texels: the light at its four corners (top left, top right, bottom left, bottom right)
    // stepped down both sides, then across each row from right to left, as R_DrawSurfaceBlock8 does.
    @inline(__always)
    private static func shadeBlock(
        corners: SIMD4<Int32>, blockShift: Int, source: [UInt8], sourceIndex: inout Int, textureWidth: Int,
        colormap: [UInt8], pixels: inout [UInt8], destination: inout Int, rowWidth: Int
    ) {
        let blockSize = 1 << blockShift
        var lightLeft = corners[0]
        var lightRight = corners[1]
        let leftStep = Int32.logicalShiftedDifference(corners[2], lightLeft, by: Int32(blockShift))
        let rightStep = Int32.logicalShiftedDifference(corners[3], lightRight, by: Int32(blockShift))
        for _ in 0..<blockSize {
            let step = (lightLeft &- lightRight) >> Int32(blockShift)
            var light = lightRight
            for texel in stride(from: blockSize - 1, through: 0, by: -1) {
                let index = sourceIndex + texel
                let color = source.indices.contains(index) ? Int(source[index]) : 0
                let shade = Int(light & 0xFF00) + color
                pixels[destination + texel] = colormap.indices.contains(shade) ? colormap[shade] : 0
                light &+= step
            }
            sourceIndex += textureWidth
            lightRight &+= rightStep
            lightLeft &+= leftStep
            destination += rowWidth
        }
    }
}
