// SPDX-License-Identifier: GPL-2.0-or-later
// The drawing data WinQuake derives from a .bsp file follows id Software's WinQuake model.c
// (Mod_LoadTextures, Mod_LoadTexinfo, Mod_LoadFaces, Mod_LoadSubmodels, RadiusFromBounds) and
// r_main.c (R_InitTextures, r_notexture_mip).
import QuakeAssets
import QuakeFoundation

/// How a face is drawn (`msurface_t.flags`).
package struct SurfaceFlags: OptionSet, Sendable {
    package let rawValue: UInt8
    package init(rawValue: UInt8) { self.rawValue = rawValue }
    package static let planeBack = SurfaceFlags(rawValue: 1 << 0)
    package static let sky = SurfaceFlags(rawValue: 1 << 1)
    package static let turbulent = SurfaceFlags(rawValue: 1 << 2)
    /// No lightmap: sky and liquids.
    package static let tiled = SurfaceFlags(rawValue: 1 << 3)
    /// The background behind every face, drawn in the clear colour.
    package static let background = SurfaceFlags(rawValue: 1 << 4)
}

/// A texture ready to light, with its place in an animation cycle (`texture_t`).
package struct BrushTexture: Sendable {
    /// A texture animates in steps of this many tenths of a second (`ANIM_CYCLE`).
    package static let animationStep = 2

    package let name: String
    package let width: Int
    package let height: Int
    /// Mip levels 0 to 3, each half the size of the one before.
    package let mipLevels: [[UInt8]]
    package var animationTotal = 0
    package var animationMinimum = 0
    package var animationMaximum = 0
    package var animationNext: Int?
    package var alternateAnimation: Int?

    package var isSky: Bool { name.hasPrefix("sky") }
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
package struct BrushSurface: Sendable {
    package let planeIndex: Int
    package let flags: SurfaceFlags
    package let surfaceEdgeRange: Range<Int>
    package let textureInfoIndex: Int
    /// Index into `BrushSurfaces.textures`.
    package let textureIndex: Int
    /// The texture-space corner of the lightmap and its size, both in texels.
    package let textureMinimum: SIMD2<Int32>
    package let extents: SIMD2<Int32>
    package let lightStyles: [4 of UInt8]
    package let lightmapOffset: Int?
}

/// Everything about a brush model's faces that WinQuake's model loader computes for the renderer.
package struct BrushSurfaces: Sendable {
    package let surfaces: [BrushSurface]
    package let textures: [BrushTexture]
    /// For each texture info, the mip-level bias its texel density earns (`mipadjust`).
    package let mipAdjust: [Float]
    /// Texture vectors of each texture info, copied for the span drawers.
    package let textureVectors: [[2 of SIMD4<Float>]]

    /// Liquids use a fixed 16384-texel extent starting at -8192.
    package static let turbulentExtent: Int32 = 16384
    package static let turbulentMinimum: Int32 = -8192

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

    /// Mod_LoadTexinfo: denser texture mapping lets a face drop to a smaller mip level sooner.
    package static func mipAdjust(of info: BSPMap.TextureInfo) -> Float {
        let sLength = CMath.length(SIMD3(info.sAxis.x, info.sAxis.y, info.sAxis.z))
        let tLength = CMath.length(SIMD3(info.tAxis.x, info.tAxis.y, info.tAxis.z))
        let average = (sLength + tLength) / 2
        if Double(average) < 0.32 { return 4 }
        if Double(average) < 0.49 { return 3 }
        if Double(average) < 0.99 { return 2 }
        return 1
    }

    /// RadiusFromBounds: the distance from the origin to the furthest corner of a model's bounds.
    package static func radius(of bounds: BSPBounds) -> Float {
        let corner = SIMD3<Float>(
            max(abs(bounds.minimum.x), abs(bounds.maximum.x)), max(abs(bounds.minimum.y), abs(bounds.maximum.y)),
            max(abs(bounds.minimum.z), abs(bounds.maximum.z)))
        return CMath.length(corner)
    }
}
