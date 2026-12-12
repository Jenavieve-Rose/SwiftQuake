// SPDX-License-Identifier: GPL-2.0-or-later
// Face records follow id Software's WinQuake model.c (Mod_LoadFaces, CalcSurfaceExtents, Mod_LoadTexinfo).
import QuakeAssets
import QuakeSoftwareRenderer
import simd

/// A brush model's faces as triangles, built once when a level loads.
///
/// Each face's loop becomes a fan of triangles that turn counter-clockwise seen from the face's front
/// (`ClipSpace.frontFaceWinding`). Every vertex carries its face number, so the shaders find the face's
/// texture and lightmap, and one contiguous run of indices belongs to each face.
struct BrushGeometry: Sendable {
    let vertices: [WorldVertex]
    let indices: [UInt32]
    /// The run of `vertices` each face's loop fills, in the map's corner order; empty for a face not drawn.
    let faceVertexRanges: [Range<Int>]
    /// The run of `indices` each face owns, by face number.
    let faceIndexRanges: [Range<Int>]
    let faces: [FaceRecord]
    let textures: [TextureRecord]
    /// Every texture's four mip levels, one after another.
    let texels: [UInt8]
    /// The drawing tables the software renderer derives from the same map: extents, flags, animations.
    let surfaces: BrushSurfaces

    init(map: BSPMap) {
        let surfaces = BrushSurfaces(map: map)
        var vertices: [WorldVertex] = []
        var indices: [UInt32] = []
        var ranges: [Range<Int>] = []
        var vertexRanges: [Range<Int>] = []
        for face in map.faces.indices {
            let start = indices.count
            let firstVertex = vertices.count
            Self.triangulate(face: face, map: map, vertices: &vertices, indices: &indices)
            ranges.append(start..<indices.count)
            vertexRanges.append(firstVertex..<vertices.count)
        }
        self.vertices = vertices
        self.indices = indices
        faceIndexRanges = ranges
        faceVertexRanges = vertexRanges
        faces = map.faces.indices.map { Self.record(face: $0, map: map, surfaces: surfaces) }
        (textures, texels) = Self.packTextures(surfaces.textures)
        self.surfaces = surfaces
    }

    // A fan from the first corner, each triangle turned to face the way the face does. Slivers are dropped.
    private static func triangulate(face: Int, map: BSPMap, vertices: inout [WorldVertex], indices: inout [UInt32]) {
        let record = map.faces[face]
        let info = map.textureInfo[record.textureInfoIndex]
        let plane = map.planes[record.planeIndex]
        let facing = record.isOnBackSide ? -plane.normal : plane.normal
        let loop = map.vertexIndices(ofFace: face).map { map.vertices[$0] }
        guard loop.count >= 3 else { return }
        let base = UInt32(vertices.count)
        for point in loop {
            let position = SIMD4(point, 1)
            let texel = SIMD2(dot(position, info.sAxis), dot(position, info.tAxis))
            vertices.append(WorldVertex(position: position, texel: texel, face: UInt32(face)))
        }
        for corner in 1..<(loop.count - 1) {
            let turn = dot(cross(loop[corner] - loop[0], loop[corner + 1] - loop[0]), facing)
            guard turn != 0 else { continue }
            let next = base + UInt32(corner)
            indices.append(contentsOf: turn > 0 ? [base, next, next + 1] : [base, next + 1, next])
        }
    }

    private static func record(face: Int, map: BSPMap, surfaces: BrushSurfaces) -> FaceRecord {
        let surface = surfaces.surfaces[face]
        let info = map.textureInfo[surface.textureInfoIndex]
        let plane = map.planes[surface.planeIndex]
        let kind: FaceKind =
            surface.flags.contains(.sky) ? .sky : surface.flags.contains(.turbulent) ? .turbulent : .lit
        let styles = (0..<4).map { UInt32(surface.lightStyles[$0]) }
        return FaceRecord(
            plane: SIMD4(plane.normal, plane.distance), sAxis: info.sAxis, tAxis: info.tAxis,
            lightGrid: SIMD4(lowHalf: surface.textureMinimum, highHalf: surface.extents),
            lighting: SIMD4(
                Int32(surface.lightmapOffset ?? -1), Int32(SoftwareRenderer.styleSlotCount(surface)), kind.rawValue,
                Int32(surface.textureIndex)),
            styles: SIMD4(styles[0], styles[1], styles[2], styles[3]))
    }

    private static func packTextures(_ textures: [BrushTexture]) -> ([TextureRecord], [UInt8]) {
        var records: [TextureRecord] = []
        var texels: [UInt8] = []
        for texture in textures {
            var offsets = SIMD4<UInt32>.zero
            for level in 0..<4 {
                offsets[level] = UInt32(texels.count)
                if texture.mipLevels.indices.contains(level) { texels.append(contentsOf: texture.mipLevels[level]) }
            }
            records.append(
                TextureRecord(mipOffsets: offsets, size: SIMD2(UInt32(texture.width), UInt32(texture.height))))
        }
        if texels.isEmpty { texels = [0] }
        return (records, texels)
    }
}
