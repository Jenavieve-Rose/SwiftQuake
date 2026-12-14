// SPDX-License-Identifier: GPL-2.0-or-later
// The drawing data WinQuake derives from a .bsp file follows id Software's WinQuake model.c
// (Mod_LoadTextures, Mod_LoadTexinfo, Mod_LoadFaces, Mod_LoadSubmodels, RadiusFromBounds) and
// r_main.c (R_InitTextures, r_notexture_mip).
import QuakeAssets
import QuakeFoundation

/// How a face is drawn (`msurface_t.flags`).
///
/// ``BrushSurfaces`` sets a face's flags when a level loads, from the face's side of its plane and the name
/// of its texture. The edge scanner copies them into each ``ScanSurface``, and the span drawers choose how to
/// fill the face from them. The bit values are this port's own and differ from WinQuake's `SURF_` constants.
///
/// ```swift
/// if surface.flags.contains(.sky) { drawSky(spans) }
/// ```
package struct SurfaceFlags: OptionSet, Sendable {
    /// The flags as a bit set.
    package let rawValue: UInt8

    /// Creates a set of flags from its bits.
    ///
    /// - Parameter rawValue: The bits of the flags to set.
    package init(rawValue: UInt8) { self.rawValue = rawValue }

    /// The face is on the back side of its plane (`SURF_PLANEBACK`), so it faces the opposite way to the
    /// plane's normal.
    package static let planeBack = SurfaceFlags(rawValue: 1 << 0)

    /// The face shows the sky (`SURF_DRAWSKY`).
    package static let sky = SurfaceFlags(rawValue: 1 << 1)

    /// The face is a liquid or teleporter surface that ripples (`SURF_DRAWTURB`).
    package static let turbulent = SurfaceFlags(rawValue: 1 << 2)

    /// No lightmap: sky and liquids.
    package static let tiled = SurfaceFlags(rawValue: 1 << 3)
    /// The background behind every face, drawn in the clear colour.
    package static let background = SurfaceFlags(rawValue: 1 << 4)
}

/// A texture ready to light, with its place in an animation cycle (`texture_t`).
///
/// ``BrushSurfaces`` makes one for each texture in a level's file, plus ``missing`` for faces whose texture is
/// absent. The animation fields are set by ``BrushSurfaces/linkAnimations(_:)``; a texture that isn't part of
/// an animation leaves them at zero and `nil`. Times are in tenths of a second, as in WinQuake's `texture_t`
/// (`anim_total`, `anim_min`, `anim_max`, `anim_next`, `alternate_anims`).
///
/// ```swift
/// let texture = BrushTexture(name: "+0slip", width: 64, height: 64, mipLevels: levels)
/// if texture.isTurbulent { /* liquid */ }
/// ```
package struct BrushTexture: Sendable {
    /// A texture animates in steps of this many tenths of a second (`ANIM_CYCLE`).
    package static let animationStep = 2

    /// The texture's name from the level file, such as `+0slip` or `*lava1`.
    package let name: String

    /// The width of the largest mip level, in texels.
    package let width: Int

    /// The height of the largest mip level, in texels.
    package let height: Int

    /// Mip levels 0 to 3, each half the size of the one before.
    package let mipLevels: [[UInt8]]

    /// The length of the texture's whole animation cycle, in tenths of a second, or 0 when it isn't animated.
    package var animationTotal = 0

    /// The start of the time window in which this frame shows, in tenths of a second from the cycle's start.
    package var animationMinimum = 0

    /// The end of this frame's time window, in tenths of a second from the cycle's start; the frame shows
    /// while the time is below it.
    package var animationMaximum = 0

    /// The index in ``BrushSurfaces/textures`` of the next frame of the cycle, or `nil` when it isn't animated.
    package var animationNext: Int?

    /// The index in ``BrushSurfaces/textures`` of the first frame of the other cycle, used when an entity's
    /// frame is not zero, or `nil` when the texture has none.
    package var alternateAnimation: Int?

    /// A Boolean value that indicates whether the texture is the sky, which is named with a `sky` prefix.
    package var isSky: Bool { name.hasPrefix("sky") }

    /// A Boolean value that indicates whether the texture is a liquid or teleporter, which is named with a
    /// `*` prefix.
    package var isTurbulent: Bool { name.hasPrefix("*") }

    /// The 16 by 16 checkerboard of indices 0 and 255 drawn where a texture is missing (`r_notexture_mip`).
    package static let missing: BrushTexture = {
        let fullSize = 16
        let levels = (0..<BSPMap.Texture.mipLevelCount).map { level in
            let size = fullSize >> level
            let half = (fullSize / 2) >> level
            return (0..<size * size).map { offset -> UInt8 in
                (offset / size < half) != (offset % size < half) ? 0 : 0xff
            }
        }
        return BrushTexture(name: "", width: fullSize, height: fullSize, mipLevels: levels)
    }()
}

/// One face prepared for drawing (`msurface_t`).
///
/// ``BrushSurfaces`` makes one for every face of a brush model when the level loads. The indices refer to
/// arrays of the model's ``BSPMap``, except ``textureIndex``, which refers to ``BrushSurfaces/textures``.
/// The renderer reads the record every frame but never changes it.
///
/// ```swift
/// let surface = tables.surfaces[face]
/// let plane = map.planes[surface.planeIndex]
/// let isLit = !surface.flags.contains(.tiled)
/// ```
package struct BrushSurface: Sendable {
    /// The index in the map's planes of the plane the face lies in.
    package let planeIndex: Int

    /// How the face is drawn.
    package let flags: SurfaceFlags

    /// The range of the map's surface-edge list that outlines the face.
    package let surfaceEdgeRange: Range<Int>

    /// The index in the map's texture infos of the face's texture mapping.
    package let textureInfoIndex: Int

    /// Index into `BrushSurfaces.textures`.
    package let textureIndex: Int
    /// The texture-space corner of the lightmap and its size, both in texels.
    ///
    /// The values are in texels of the largest mip level (`texturemins`), as multiples of 16. Sky and liquid
    /// faces get fixed values instead (see ``BrushSurfaces/turbulentMinimum``).
    package let textureMinimum: SIMD2<Int32>

    /// The size in texels of the lightmapped area, across and down (`extents`).
    ///
    /// A multiple of 16, because the lightmap has one sample every 16 texels, so a face has
    /// `extents / 16 + 1` samples in each direction.
    package let extents: SIMD2<Int32>

    /// The light style of each of the face's up to four lightmaps; 255 marks one the face doesn't have.
    package let lightStyles: [4 of UInt8]

    /// The byte offset of the face's first lightmap in the level's lighting, or `nil` when it has none.
    package let lightmapOffset: Int?
}

/// Everything about a brush model's faces that WinQuake's model loader computes for the renderer.
///
/// One value is made for the world and one for each brush submodel, from its ``BSPMap``, when a level is
/// prepared. It holds the faces as ``BrushSurface`` values, the level's textures with their animation links,
/// and two per-texture-info tables. All of it is read-only once built.
///
/// ```swift
/// let tables = BrushSurfaces(map: world.map)
/// let index = tables.animatedTexture(tables.surfaces[0].textureIndex, time: time, entityFrame: 0)
/// let texture = tables.textures[index]
/// ```
package struct BrushSurfaces: Sendable {
    /// The model's faces, in the same order as the map's faces.
    package let surfaces: [BrushSurface]

    /// The level's textures in file order, then ``BrushTexture/missing`` as the last element.
    ///
    /// A face whose texture is absent from the file or out of range points at the last element.
    package let textures: [BrushTexture]

    /// For each texture info, the mip-level bias its texel density earns (`mipadjust`).
    package let mipAdjust: [Float]
    /// Texture vectors of each texture info, copied for the span drawers.
    package let textureVectors: [[2 of SIMD4<Float>]]

    /// The fixed extent in texels, in each direction, of a sky or liquid face: 16384.
    ///
    /// Liquids use a fixed 16384-texel extent starting at -8192.
    package static let turbulentExtent: Int32 = 16384

    /// The fixed texture minimum in texels, in each direction, of a sky or liquid face: -8192.
    package static let turbulentMinimum: Int32 = -8192

    /// Creates the drawing data for every face and texture of a brush model.
    ///
    /// The initializer links texture animations, works out each texture info's mip bias, and flags each face
    /// as sky or turbulent from its texture's name. A face on a sky or liquid texture gets the fixed extent
    /// and minimum instead of the map's own.
    ///
    /// - Parameter map: The map the model comes from.
    package init(map: BSPMap) {
        var textures = map.textures.map { texture -> BrushTexture? in
            texture.map {
                BrushTexture(name: $0.name, width: $0.width, height: $0.height, mipLevels: $0.mipLevels.elements)
            }
        }
        Self.linkAnimations(&textures)
        let missingIndex = textures.count
        self.textures = textures.map { $0 ?? .missing } + [.missing]
        mipAdjust = map.textureInfo.map { Self.mipAdjust(of: $0) }
        textureVectors = map.textureInfo.map { [$0.sAxis, $0.tAxis] }
        surfaces = map.faces.indices.map { index in
            let face = map.faces[index]
            let info = map.textureInfo[face.textureInfoIndex]
            let found = map.textures.indices.contains(info.textureIndex) && textures[info.textureIndex] != nil
            let textureIndex = found ? info.textureIndex : missingIndex
            let texture = found ? textures[info.textureIndex] : BrushTexture.missing
            var flags: SurfaceFlags = face.isOnBackSide ? [.planeBack] : []
            let extents = map.surfaceExtents[index]
            var minimum = SIMD2<Int32>(truncatingIfNeeded: extents.textureMinimum)
            var size = SIMD2<Int32>(truncatingIfNeeded: extents.size)
            if texture?.isSky == true {
                flags.formUnion([.sky, .tiled])
            } else if texture?.isTurbulent == true {
                flags.formUnion([.turbulent, .tiled])
                minimum = SIMD2(repeating: Self.turbulentMinimum)
                size = SIMD2(repeating: Self.turbulentExtent)
            }
            return BrushSurface(
                planeIndex: face.planeIndex, flags: flags, surfaceEdgeRange: face.surfaceEdgeRange,
                textureInfoIndex: face.textureInfoIndex, textureIndex: textureIndex, textureMinimum: minimum,
                extents: size, lightStyles: face.lightStyles, lightmapOffset: face.lightmapOffset)
        }
    }

    /// Returns the mip level bias of a texture mapping, as `Mod_LoadTexinfo` works it out.
    ///
    /// Denser texture mapping lets a face drop to a smaller mip level sooner.
    ///
    /// The bias comes from the average length of the texture's two axes: below 0.32 it is 4, below 0.49 it is
    /// 3, below 0.99 it is 2, and otherwise 1.
    ///
    /// ```swift
    /// let bias = BrushSurfaces.mipAdjust(of: map.textureInfo[face.textureInfoIndex])
    /// ```
    ///
    /// - Parameter info: The texture mapping, whose axes are measured in `xyz`.
    /// - Returns: The bias, from 1 to 4.
    package static func mipAdjust(of info: BSPMap.TextureInfo) -> Float {
        let sLength = CMath.length(SIMD3(info.sAxis.x, info.sAxis.y, info.sAxis.z))
        let tLength = CMath.length(SIMD3(info.tAxis.x, info.tAxis.y, info.tAxis.z))
        let average = (sLength + tLength) / 2
        if Double(average) < 0.32 { return 4 }
        if Double(average) < 0.49 { return 3 }
        if Double(average) < 0.99 { return 2 }
        return 1
    }

    /// Returns the distance from the origin to the furthest corner of a model's bounds (`RadiusFromBounds`).
    ///
    /// ```swift
    /// let radius = BrushSurfaces.radius(of: info.cullingBounds)
    /// ```
    ///
    /// - Parameter bounds: The model's bounding box, in model space.
    /// - Returns: The length of the corner whose coordinates are the larger magnitudes of the minimum and
    ///   maximum on each axis.
    package static func radius(of bounds: BSPBounds) -> Float {
        let corner = SIMD3<Float>(
            max(abs(bounds.minimum.x), abs(bounds.maximum.x)), max(abs(bounds.minimum.y), abs(bounds.maximum.y)),
            max(abs(bounds.minimum.z), abs(bounds.maximum.z)))
        return CMath.length(corner)
    }
}
