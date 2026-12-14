// SPDX-License-Identifier: GPL-2.0-or-later
// Face records follow id Software's WinQuake model.c (Mod_LoadFaces, CalcSurfaceExtents, Mod_LoadTexinfo).
import QuakeAssets
import QuakeSoftwareRenderer
import simd

/// A brush model's faces as triangles and shader records, built once when a level loads.
///
/// ``GPUBrush`` makes one for the world map and one for every brush model that comes from its own `.bsp`
/// file, then copies each array into a buffer the world shader reads. The arrays also stay on the CPU,
/// because ``FramePlan`` picks the visible faces' indices out of ``indices`` every frame.
///
/// The members fit together by face number, which is the face's index in the map's `faces`:
///
/// - ``vertices`` holds one ``WorldVertex`` for each corner of each face, and ``faceVertexRanges`` says
///   which run belongs to a face.
/// - ``indices`` turns each face's corners into a fan of triangles that turn counter-clockwise seen from
///   the face's front (``ClipSpace/frontFaceWinding``), and ``faceIndexRanges`` says which run belongs
///   to a face.
/// - ``faces`` has one ``FaceRecord`` for each face. Every vertex carries its face number, so the shader
///   finds the record, and through it the face's entry in ``textures`` and its pixels in ``texels``.
/// - ``surfaces`` is the software renderer's view of the same faces, used on the CPU to choose mip levels
///   and animated textures.
///
/// ```swift
/// let geometry = BrushGeometry(map: map)
/// let vertices = try device.makeSharedBuffer(geometry.vertices, label: "\(map.file) vertices")
/// let indices = try device.makeSharedBuffer(geometry.indices, label: "\(map.file) indices")
/// ```
struct BrushGeometry: Sendable {
    /// The corners of every face, face after face in the map's order.
    ///
    /// Faces don't share vertices, because each vertex names its face.
    let vertices: [WorldVertex]

    /// The triangles of every face, three indices into ``vertices`` for each, face after face.
    let indices: [UInt32]

    /// The run of ``vertices`` each face's corners fill, by face number.
    ///
    /// The corners are in the map's order around the face. The run is empty for a face with fewer than
    /// three corners, which isn't drawn.
    let faceVertexRanges: [Range<Int>]

    /// The run of ``indices`` each face owns, by face number.
    ///
    /// The run is empty for a face that has no triangle with any area.
    let faceIndexRanges: [Range<Int>]

    /// The unchanging facts the shader needs about each face, by face number.
    let faces: [FaceRecord]

    /// The place of each texture's mip levels in ``texels``.
    ///
    /// There is one record for each texture in `surfaces.textures`, in the same order, which is the order
    /// faces refer to textures by.
    let textures: [TextureRecord]

    /// The palette indices of every texture's four mip levels, one after another.
    ///
    /// The array is never empty: a model with no texture pixels holds a single 0, so that a buffer can
    /// always be made from it.
    let texels: [UInt8]

    /// The drawing tables the software renderer derives from the same map: extents, flags, animations.
    let surfaces: BrushSurfaces

    /// Creates the triangles and records of every face of `map`.
    ///
    /// - Parameter map: The world map or a brush model's own map.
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

    /// Appends the corners of `face` to `vertices` and a fan of triangles over them to `indices`.
    ///
    /// The fan starts at the face's first corner. Each triangle is wound so that it turns
    /// counter-clockwise seen from the side the face looks out of, whichever way round the map lists the
    /// corners. A triangle with no area is dropped, and a face with fewer than three corners adds
    /// nothing.
    ///
    /// - Parameters:
    ///   - face: The face's index in the map's `faces`.
    ///   - map: The map the face belongs to.
    ///   - vertices: The vertices made so far. The face's corners are appended in the map's order.
    ///   - indices: The indices made so far. Three are appended for each triangle kept.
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

    /// Returns the shader's record of `face`: its plane, texture axes, lightmap and kind.
    ///
    /// The lightmap's corner and extent come from `surfaces`, which works them out as WinQuake's
    /// `CalcSurfaceExtents` does (`model.c`). A sky face is ``FaceKind/sky``, a liquid or teleporter face
    /// is ``FaceKind/turbulent``, and every other face is ``FaceKind/lit``.
    ///
    /// - Parameters:
    ///   - face: The face's index in the map's `faces`.
    ///   - map: The map the face belongs to.
    ///   - surfaces: The software renderer's tables for `map`.
    /// - Returns: The record the world shader reads for the face.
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

    /// Returns the pixels of `textures` packed into one array, with a record of where each texture's mip
    /// levels start.
    ///
    /// A texture with fewer than four mip levels adds no bytes for the missing ones; their offsets are
    /// where they would have started.
    ///
    /// - Parameter textures: The model's textures, in the order faces refer to them.
    /// - Returns: One record for each texture, and the packed pixels. The pixels are a single 0 when no
    ///   texture has any.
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
