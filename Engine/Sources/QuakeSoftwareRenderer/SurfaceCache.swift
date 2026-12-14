// SPDX-License-Identifier: GPL-2.0-or-later
// Lit surfaces follow id Software's WinQuake d_surf.c (D_CacheSurface, the 600 KB cache of
// SURFCACHE_SIZE_AT_320X200) and r_surf.c (R_DrawSurface, R_DrawSurfaceBlock8_mip0…3).
import QuakeFoundation

/// A face's texture with its lightmap applied, at one mip level (`surfcache_t`).
///
/// ``SurfaceCache`` keeps these between frames. The texture index and light brightnesses recorded here are
/// what ``SurfaceCache/reusable(_:textureIndex:lightAdjust:frame:)`` compares to decide whether the pixels
/// are still right (WinQuake's `texture` and `lightadj` fields, which `D_CacheSurface` checks).
///
/// ```swift
/// let built = CachedSurface(
///     textureIndex: build.textureIndex, lightAdjust: build.lightAdjust, hasDynamicLight: build.hasDynamicLight,
///     width: build.size.x, pixels: pixels, lastUsedFrame: frameCount)
/// ```
struct CachedSurface: Sendable {
    /// The index of the animation frame the pixels were built from, in the model's array of textures.
    let textureIndex: Int

    /// The brightness of each of the face's four light styles when the pixels were built.
    let lightAdjust: [4 of Int]

    /// A Boolean value that indicates whether the surface was built with dynamic light, so it is good for one
    /// frame only.
    let hasDynamicLight: Bool

    /// The width of the surface in texels at this mip level, which is the length of one row of `pixels`.
    let width: Int

    /// The lit texels as colormap indices, row by row from the top left.
    let pixels: [UInt8]

    /// The number of the frame that last used this surface, which decides what is evicted first.
    var lastUsedFrame: Int
}

/// What D_CacheSurface needs to build one surface, gathered on the renderer's thread; `pixels()` reads nothing
/// else, so many builds can run at once.
///
/// ``SoftwareRenderer`` makes one in `surfaceLookup(_:mipLevel:entityFrame:)` when the cache has no usable
/// surface. It holds copies of everything the build reads, including the finished light map, so the pixels can
/// be made on any thread and the result handed to ``SurfaceCache/store(_:for:)``.
///
/// ```swift
/// let build = SurfaceBuild(
///     key: key, textureIndex: textureIndex, lightAdjust: adjust, hasDynamicLight: isLitNow,
///     texture: brush.tables.textures[textureIndex], mipLevel: mipLevel,
///     textureMinimum: surface.textureMinimum, size: size, lightWidth: lightWidth, lights: lights,
///     colormap: colormap)
/// let pixels = build.pixels()
/// ```
struct SurfaceBuild: Sendable {
    /// The face and mip level the surface is for, and where it will be cached.
    let key: SurfaceCacheKey

    /// The index of the texture frame being lit, in the model's array of textures.
    let textureIndex: Int

    /// The brightness of each of the face's four light styles this frame.
    let lightAdjust: [4 of Int]

    /// A Boolean value that indicates whether dynamic lights are in the light map.
    let hasDynamicLight: Bool

    /// The texture to tile across the face.
    let texture: BrushTexture

    /// The mip level to build, from 0 for the largest to 3 for the smallest.
    let mipLevel: Int

    /// The texel of the face's top left corner at mip level 0, in texture space (`texturemins`).
    let textureMinimum: SIMD2<Int32>

    /// The width and height of the surface in texels at `mipLevel`.
    let size: SIMD2<Int>

    /// The number of light samples in one row of ``lights``.
    let lightWidth: Int

    /// The light map: one 8.8 shade value for each sample, row by row, where a low value is bright.
    let lights: [Int32]

    /// The colormap that turns a texel and a shade into a palette index, 256 texels for each shade.
    let colormap: [UInt8]

    /// Returns the lit texels (D_CacheSurface's R_DrawSurface).
    ///
    /// - Returns: `size.x * size.y` colormap indices, row by row from the top left.
    func pixels() -> [UInt8] {
        SurfaceBuilder.build(
            texture: texture, mipLevel: mipLevel, textureMinimum: textureMinimum, size: size, lightWidth: lightWidth,
            lights: lights, colormap: colormap)
    }
}

/// A surface from the cache, or the build that makes it.
///
/// `SoftwareRenderer.surfaceLookup(_:mipLevel:entityFrame:)` returns one. A caller that gets `.build` makes
/// the pixels with ``SurfaceBuild/pixels()`` and stores the result, on any thread it likes.
///
/// ```swift
/// switch surfaceLookup(face, mipLevel: mipLevel, entityFrame: entityFrame) {
/// case .cached(let cached): use(cached)
/// case .build(let build): use(store(build, pixels: build.pixels()))
/// case nil: break
/// }
/// ```
enum SurfaceLookup {
    /// A surface that is still good for this frame.
    case cached(CachedSurface)

    /// A surface that must be built, with everything the build needs.
    case build(SurfaceBuild)
}

/// Which face and mip level a cached surface belongs to.
///
/// A face has up to four cached surfaces, one for each mip level the renderer has drawn it at.
///
/// ```swift
/// let key = SurfaceCacheKey(face: face, mipLevel: mipLevel)
/// ```
struct SurfaceCacheKey: Sendable, Hashable {
    /// The brush model and the surface in it.
    let face: FaceReference

    /// The mip level, from 0 for the largest to 3 for the smallest.
    let mipLevel: Int
}

/// Lit surfaces kept between frames, bounded in size and emptied on a new level.
///
/// Reusing a surface only saves time: the pixels are rebuilt identically whenever they are needed again,
/// so what is evicted never changes the picture.
///
/// The cache is a dictionary from ``SurfaceCacheKey`` to ``CachedSurface``, with a running total of the
/// bytes of pixels it holds. ``reusable(_:textureIndex:lightAdjust:frame:)`` looks a surface up and marks it
/// used, and ``store(_:for:)`` adds one, evicting the least recently used until the total fits ``byteBudget``.
///
/// ```swift
/// var cache = SurfaceCache(byteBudget: ScreenGeometry.classic.surfaceCacheBytes)
/// if let hit = cache.reusable(key, textureIndex: index, lightAdjust: adjust, frame: frameCount) {
///     draw(hit)
/// } else {
///     cache.store(built, for: key)
/// }
/// ```
struct SurfaceCache: Sendable {
    /// WinQuake's cache for a 320 by 200 screen.
    static let byteBudget = 600 * 1024

    /// The most bytes kept (D_SurfaceCacheForRes for the current screen).
    let byteBudget: Int

    /// Creates an empty cache that keeps at most `byteBudget` bytes of pixels.
    ///
    /// - Parameter byteBudget: The most bytes of pixels to keep. The default is ``byteBudget``, WinQuake's
    ///   size for a 320 by 200 screen.
    init(byteBudget: Int = Self.byteBudget) {
        self.byteBudget = byteBudget
    }

    /// The surfaces held, by face and mip level.
    private(set) var entries: [SurfaceCacheKey: CachedSurface] = [:]

    /// The total number of bytes of pixels in ``entries``.
    private(set) var byteCount = 0

    /// Empties the cache, as a new level needs.
    mutating func removeAll() {
        entries.removeAll()
        byteCount = 0
    }

    /// Returns the cached surface for `key` if it is still good for this texture frame and lighting.
    ///
    /// A surface built with dynamic light is never reusable. A surface that is returned is marked as used in
    /// `frame`, so eviction leaves it for last.
    ///
    /// - Parameters:
    ///   - key: The face and mip level wanted.
    ///   - textureIndex: The index of the texture frame the face shows now.
    ///   - lightAdjust: The brightness of each of the face's four light styles now.
    ///   - frame: The number of the frame being drawn.
    /// - Returns: The cached surface, or `nil` when there is none or it is out of date.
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
    ///
    /// A surface already held for `key` is replaced.
    ///
    /// - Parameters:
    ///   - surface: The surface to keep.
    ///   - key: The face and mip level it belongs to.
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
///
/// This is the pixel work of a ``SurfaceBuild``. It only reads its arguments, so it can run on any thread.
/// The light map has one sample every 16 texels at mip 0; the light between samples is interpolated down the
/// block's two sides and then across each row, as `R_DrawSurfaceBlock8_mip0` and its smaller siblings do.
///
/// ```swift
/// let pixels = SurfaceBuilder.build(
///     texture: texture, mipLevel: 0, textureMinimum: surface.textureMinimum, size: size,
///     lightWidth: lightWidth, lights: lights, colormap: colormap)
/// ```
enum SurfaceBuilder {
    /// Returns a face's texture tiled across it and shaded by its light map.
    ///
    /// A mip level the texture doesn't have gives a surface of zeros. The texture is read with wrapping, so a
    /// face larger than its texture repeats it.
    ///
    /// - Parameters:
    ///   - texture: The texture to tile.
    ///   - mipLevel: The mip level to build, from 0 for the largest to 3 for the smallest.
    ///   - textureMinimum: The texel of the face's top left corner at mip level 0.
    ///   - size: The width and height of the surface in texels at `mipLevel`.
    ///   - lightWidth: The number of light samples in one row of `lights`.
    ///   - lights: The 8.8 shade values, row by row, where a low value is bright.
    ///   - colormap: The colormap that turns a texel and a shade into a palette index.
    /// - Returns: `size.x * size.y` colormap indices, row by row from the top left.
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

    /// Shades one square block of texels from the light at its four corners.
    ///
    /// The light is stepped down both sides of the block, then across each row from right to left, as
    /// `R_DrawSurfaceBlock8_mip0` does. `sourceIndex` and `destination` are left at the start of the next
    /// block down.
    ///
    /// - Parameters:
    ///   - corners: The light at the block's top left, top right, bottom left and bottom right.
    ///   - blockShift: The log base 2 of the block's side: 4 at mip 0, down to 1 at mip 3.
    ///   - source: The texture's texels at this mip level.
    ///   - sourceIndex: The index in `source` of the block's first texel; advanced a row at a time.
    ///   - textureWidth: The width of `source` in texels.
    ///   - colormap: The colormap that turns a texel and a shade into a palette index.
    ///   - pixels: The surface being built.
    ///   - destination: The index in `pixels` of the block's first texel; advanced a row at a time.
    ///   - rowWidth: The width of the surface in texels.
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
