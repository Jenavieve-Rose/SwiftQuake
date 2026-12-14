// SPDX-License-Identifier: GPL-2.0-or-later
// Disk layout and loading follow id Software's WinQuake bspfile.h and model.c (Mod_LoadBrushModel).
import Foundation
import QuakeFoundation

/// A `.bsp` level: geometry, textures, lighting, visibility and collision hulls, read from any ``BSPFormat``.
///
/// Decoding validates the indices between records, so code that walks the map doesn't need bounds checks of
/// its own. There is one exception: under the extended profile a ``TextureInfo/textureIndex`` may lie outside
/// ``textures``, as in vkQuake, and the face is drawn with a stand-in texture.
///
/// A map is read once with ``init(data:file:source:profile:sidecars:)`` and never changes afterwards. Each
/// lump of the file becomes an array of decoded records, and records refer to one another by index: a node
/// names a plane and its children, a face names its plane, its surface edges and its texture info, and a
/// model names its faces and the roots of its trees. Model 0 is the world; ``world`` is a shortcut for it.
/// The records are the same types whatever ``format`` the file has. Queries that walk the trees are in
/// `BSPMap+Queries.swift`, and the checks that make them safe are in `BSPMap+Validation.swift`.
///
/// The ``profile`` decides which files are accepted: classic takes version 29 within WinQuake's limits, and
/// extended takes every format under vkQuake's rules and may replace or add to the file's lumps with
/// ``BSPSidecars``.
///
/// ```swift
/// let map = try BSPMap(data: data, file: "maps/e1m1.bsp", source: "id1/pak0.pak")
/// let leaf = map.leafIndex(containing: SIMD3(0, 0, 0))
/// let contents = map.leaves[leaf].contents
/// ```
public struct BSPMap: Sendable {
    /// The version number of WinQuake's `.bsp` files, and the only one the classic profile accepts.
    ///
    /// The extended profile also accepts the BSP2 formats, which start with a text tag instead (see
    /// ``BSPFormat``).
    public static let version: Int32 = 29

    /// A section of a BSP file, in the order the file's header lists them.
    ///
    /// A BSP file starts with a version and a directory of fifteen lumps, the same in every format. Each
    /// directory entry gives a lump's offset and length; the lump's raw value is its position in that
    /// directory. Most lumps are arrays of fixed-size records, whose size on disk depends on the format (see
    /// ``BSPFormat/recordSize(of:)``).
    enum Lump: Int, CaseIterable {
        /// The entities as text: one `{ "key" "value" … }` block for each, the world first.
        case entities

        /// The planes that nodes, faces and clip nodes refer to.
        case planes

        /// The directory of textures, then each texture's header and four mip levels.
        case textures

        /// The vertices that edges refer to.
        case vertices

        /// The run-length compressed potentially visible sets, one row for each leaf.
        case visibility

        /// The nodes of the rendering tree.
        case nodes

        /// How each texture is laid onto the faces that use it.
        case textureInfo

        /// The faces of every brush model.
        case faces

        /// The lightmap samples, one byte each.
        case lighting

        /// The nodes of the collision hulls.
        case clipNodes

        /// The leaves of the rendering tree.
        case leaves

        /// The face indices that leaves refer to.
        case markSurfaces

        /// The edges: pairs of vertex indices.
        case edges

        /// The signed edge indices that faces refer to.
        case surfaceEdges

        /// The brush models: the world first, then doors, platforms and other brush entities.
        case models

        /// The size of the file's header in bytes: the version, then an offset and a length for each lump.
        static let headerSize = 4 + allCases.count * 8

        /// The lump's name as WinQuake and its tools spell it, used in error messages.
        var name: String {
            switch self {
            case .textureInfo: "texinfo"
            case .clipNodes: "clipnodes"
            case .markSurfaces: "marksurfaces"
            case .surfaceEdges: "surfedges"
            default: String(describing: self)
            }
        }
    }

    /// The name of the map file, as given when it was loaded.
    public let file: String

    /// The on-disk layout the file was read from, which is always ``BSPFormat/bsp29`` under the classic profile.
    public let format: BSPFormat

    /// The rules the map was decoded and validated under.
    ///
    /// They also choose ``surfaceExtentLimit`` and the precision of ``surfaceExtents``.
    public let profile: EngineProfile

    /// The pack or directory the map was loaded from.
    public let source: String

    /// The entities in file order, the world first.
    ///
    /// They come from an external `.ent` file instead of the map when the sidecars have one.
    public let entities: [Entity]

    /// The planes that nodes, faces and clip nodes refer to.
    public let planes: [Plane]

    /// The map's textures in directory order, with `nil` where the map holds no usable texture.
    ///
    /// An entry is `nil` when the compiler could not find the texture or, under the extended profile, when its
    /// width or height is zero. The extended profile can take a texture from a WAD the level names.
    public let textures: [Texture?]

    /// The vertices that ``edges`` refer to, in world units.
    public let vertices: [SIMD3<Float>]

    /// Run-length compressed potentially-visible sets, one row per leaf.
    ///
    /// A leaf's ``Leaf/visibilityOffset`` says where its row starts. The rows come from an external `.vis` file
    /// instead of the map when the sidecars have one.
    public let visibility: [UInt8]

    /// The nodes of the rendering tree.
    public let nodes: [Node]

    /// How each texture is laid onto the faces that use it.
    public let textureInfo: [TextureInfo]

    /// The faces of every model, in the order of the file.
    public let faces: [Face]

    /// Lightmap samples, one byte each, addressed by ``Face/lightmapOffset``.
    public let lighting: [UInt8]

    /// A `.lit` sidecar's samples, or `nil` when the map has none.
    ///
    /// There are three bytes, red, green and blue, for each byte of ``lighting``, so a face's samples start at
    /// `3 * lightmapOffset`. The renderers that read ``lighting`` are unchanged by it.
    public let colouredLighting: [UInt8]?

    /// What ``BSPSidecars`` gave this map and why any sidecar was refused, one line for each.
    ///
    /// It's always empty under the classic profile.
    public let sidecarNotes: [String]

    /// The nodes of the collision hulls, which a model's ``Submodel/clipHullRoots`` start from.
    public let clipNodes: [ClipNode]

    /// The leaves of the rendering tree.
    ///
    /// They come from an external `.vis` file instead of the map, together with ``visibility``, when the
    /// sidecars have one.
    public let leaves: [Leaf]

    /// Face indices referenced by leaves.
    public let markSurfaces: [Int]

    /// The edges: each holds the indices of its two vertices.
    public let edges: [SIMD2<Int>]

    /// Signed edge indices.
    ///
    /// A negative value walks edge `-n` backwards.
    public let surfaceEdges: [Int]

    /// The brush models: model 0 is the world, and the others are doors, platforms and other brush entities.
    public let submodels: [Submodel]

    /// The lightmap position of each face, indexed like ``faces``.
    ///
    /// Each comes from ``validatedSurfaceExtents(ofFace:)`` as the map loads.
    public private(set) var surfaceExtents: [SurfaceExtents] = []

    /// File offset of each lump, indexed by `Lump.rawValue`, used to locate validation errors.
    let lumpOffsets: [15 of Int]

    /// The world: model 0.
    public var world: Submodel { submodels[0] }

    /// Creates a map by decoding and validating the contents of a `.bsp` file under a profile's rules.
    ///
    /// The classic profile accepts version 29 within WinQuake's limits. The extended profile accepts every
    /// ``BSPFormat`` with vkQuake's load rules (see `BSPMap+Validation.swift`).
    ///
    /// Every lump is checked for range, overlap and record size. Then the indices between records are checked,
    /// both trees are checked for cycles, each face's lightmap extents are computed, and every visibility row
    /// is decoded once. An entity file or visibility entry in `sidecars` replaces the map's own lumps and is
    /// checked the same way.
    ///
    /// ```swift
    /// let map = try BSPMap(
    ///     data: file.contents, file: file.path, source: file.source, profile: .extended,
    ///     sidecars: files.sidecars(forMap: file, isLevel: true))
    /// ```
    ///
    /// - Parameters:
    ///   - data: The whole file.
    ///   - file: The file's name, used in error messages and kept as ``file``.
    ///   - source: The pack or directory the file came from, kept as ``source``.
    ///   - profile: The engine whose formats, limits and load rules apply, kept as ``profile``.
    ///   - sidecars: The external files and WADs found for the map. The classic profile ignores them, because
    ///     WinQuake reads no sidecars.
    /// - Throws: `MalformedDataError` when the profile doesn't accept the file's format, a lump is out of range
    ///   or overlaps another, a record is malformed, or an index points outside the records it refers to.
    public init(
        data: Data, file: String, source: String = "memory", profile: EngineProfile = .classic,
        sidecars: BSPSidecars = BSPSidecars()
    ) throws {
        guard let format = BSPFormat(header: data), profile == .extended || format == .bsp29 else {
            throw MalformedDataError(
                file: file, section: "header", offset: 0,
                reason: profile == .extended
                    ? "expected BSP version 29, 2PSB or BSP2, not \(BSPFormat.describe(header: data))"
                    : "expected BSP version 29, not \(BSPFormat.describe(header: data))")
        }
        // WinQuake reads no sidecars: under classic any that were passed are ignored.
        let sidecars = profile == .extended ? sidecars : BSPSidecars()
        let lumps = try Self.readLumps(data: data, file: file)
        func reader(for lump: Lump) -> BinaryReader { lumps[lump.rawValue] }
        func count(_ lump: Lump) -> Int { reader(for: lump).count / format.recordSize(of: lump) }
        func records<Record>(_ lump: Lump, _ decode: (inout BinaryReader) throws -> Record) throws -> [Record] {
            var reader = reader(for: lump)
            let size = format.recordSize(of: lump)
            try reader.require(reader.count.isMultiple(of: size), "partial \(size)-byte record")
            return try (0..<reader.count / size).map { _ in try decode(&reader) }
        }

        self.file = file
        self.format = format
        self.profile = profile
        self.source = source
        lumpOffsets = [15 of Int] { lumps[$0].fileOffset }
        entities = try EntityParser.parse(sidecars.entities?.reader ?? reader(for: .entities))
        planes = try records(.planes, Self.readPlane)
        textures = try Self.decodeTextures(reader(for: .textures), profile: profile, wads: sidecars.wads)
        vertices = try records(.vertices) { try $0.readVector3() }
        visibility = Array(sidecars.visibility?.rows.bytes ?? reader(for: .visibility).bytes)
        let nodeCount = count(.nodes)
        nodes = try records(.nodes) { try Self.readNode(&$0, format: format, nodeCount: nodeCount) }
        textureInfo = try records(.textureInfo, Self.readTextureInfo)
        faces = try records(.faces) { try Self.readFace(&$0, format: format).withLightStyles(for: profile) }
        lighting = Array(reader(for: .lighting).bytes)
        colouredLighting = sidecars.colouredLighting.map { Array($0.bytes) }
        sidecarNotes = sidecars.notes
        let clipNodeCount = count(.clipNodes)
        clipNodes = try records(.clipNodes) { try Self.readClipNode(&$0, format: format, clipNodeCount: clipNodeCount) }
        leaves =
            try sidecars.visibility.map { try Self.decodeExternalLeaves($0.leaves) }
            ?? records(.leaves) { try Self.readLeaf(&$0, format: format) }
        markSurfaces = try records(.markSurfaces) { try $0.readIndex(wide: format.hasWideIndices) }
        edges = try records(.edges) {
            SIMD2(try $0.readIndex(wide: format.hasWideIndices), try $0.readIndex(wide: format.hasWideIndices))
        }
        surfaceEdges = try records(.surfaceEdges) { try $0.readInt(as: Int32.self) }
        submodels = try records(.models, Self.readSubmodel)
        try validateReferences()
        surfaceExtents = try faces.indices.map { try validatedSurfaceExtents(ofFace: $0) }
        try validateVisibility()
    }

    /// Reads the header's fifteen lump ranges.
    ///
    /// The directory is the same in every format. The version in front of it is skipped, because the caller has
    /// already checked it. Errors point at the header entry holding the bad offset or length.
    ///
    /// - Parameters:
    ///   - data: The whole file.
    ///   - file: The file's name, used in error messages.
    /// - Returns: A reader for each lump, indexed by the lump's raw value.
    /// - Throws: `MalformedDataError` when the file is shorter than the header, a lump starts inside the header
    ///   or runs past the end of the file, or two lumps overlap.
    private static func readLumps(data: Data, file: String) throws -> [15 of BinaryReader] {
        var header = BinaryReader(data, file: file)
        _ = try header.read(Int32.self)
        let lumps = try [15 of BinaryReader] { index in
            let lump = Lump.allCases[index]
            let entry = header
            let offset = try header.readInt(as: Int32.self)
            let length = try header.readInt(as: Int32.self)
            func entryError(_ reason: String) -> MalformedDataError {
                MalformedDataError(file: file, section: lump.name, offset: entry.fileOffset, reason: reason)
            }
            guard length == 0 || offset >= Lump.headerSize else { throw entryError("lump starts inside the header") }
            guard offset >= 0, length >= 0, offset <= data.count, length <= data.count - offset else {
                throw entryError("range \(offset) + \(length) exceeds \(data.count) bytes")
            }
            return try BinaryReader(data, file: file).subreader(at: offset, length: length, section: lump.name)
        }
        try requireDisjoint(lumps.elements)
        return lumps
    }

    /// Throws if two lumps share any bytes of the file.
    ///
    /// - Parameter lumps: A reader for each lump; empty lumps are ignored.
    /// - Throws: `MalformedDataError` naming the later of two overlapping lumps.
    private static func requireDisjoint(_ lumps: [BinaryReader]) throws {
        let ordered = lumps.filter { $0.count > 0 }.sorted { $0.fileOffset < $1.fileOffset }
        for (earlier, later) in zip(ordered, ordered.dropFirst()) {
            try later.require(earlier.fileOffset + earlier.count <= later.fileOffset, "overlaps \(earlier.section)")
        }
    }
}
