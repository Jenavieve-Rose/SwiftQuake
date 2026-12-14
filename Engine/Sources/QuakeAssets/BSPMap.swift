// SPDX-License-Identifier: GPL-2.0-or-later
// Disk layout and loading follow id Software's WinQuake bspfile.h and model.c (Mod_LoadBrushModel).
import Foundation
import QuakeFoundation

/// A version 29 `.bsp` level: geometry, textures, lighting, visibility and collision hulls.
///
/// Decoding validates every index, so code that walks the map never needs bounds checks of its own.
///
/// A map is read once with ``init(data:file:source:)`` and never changes afterwards. Each lump of the
/// file becomes an array of decoded records, and records refer to one another by index: a node names a
/// plane and its children, a face names its plane, its surface edges and its texture info, and a model
/// names the first face and the roots of its trees. Model 0 is the world; ``world`` is a shortcut for
/// it. Queries that walk the trees are in `BSPMap+Queries.swift`, and the checks that make them safe
/// are in `BSPMap+Validation.swift`.
///
/// ```swift
/// let map = try BSPMap(data: data, file: "maps/e1m1.bsp", source: "id1/pak0.pak")
/// let leaf = map.leafIndex(containing: SIMD3(0, 0, 0))
/// let contents = map.leaves[leaf].contents
/// ```
public struct BSPMap: Sendable {
    /// The version number a `.bsp` file must start with: the one Quake uses.
    public static let version: Int32 = 29

    /// A section of a BSP file, in the order the file's header lists them.
    ///
    /// A BSP file starts with a version number and a directory of fifteen lumps. Each directory entry
    /// gives a lump's offset and length; the lump's raw value is its position in that directory. Most
    /// lumps are arrays of fixed-size records (see ``recordSize``).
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

        /// The size in bytes of one record of the lump, or 1 for a lump of raw bytes.
        var recordSize: Int {
            switch self {
            case .entities, .textures, .visibility, .lighting: 1
            case .planes: 20
            case .vertices: 12
            case .nodes: 24
            case .textureInfo: 40
            case .faces: 20
            case .clipNodes: 8
            case .leaves: 28
            case .markSurfaces: 2
            case .edges: 4
            case .surfaceEdges: 4
            case .models: 64
            }
        }
    }

    /// The name of the map file, as given when it was loaded.
    public let file: String

    /// The pack or directory the map was loaded from.
    public let source: String
    /// The entities in file order, the world first.
    public let entities: [Entity]

    /// The planes that nodes, faces and clip nodes refer to.
    public let planes: [Plane]

    /// `nil` where the map references a texture the compiler could not find.
    public let textures: [Texture?]

    /// The vertices that ``edges`` refer to, in world units.
    public let vertices: [SIMD3<Float>]

    /// Run-length compressed potentially-visible sets, one row per leaf.
    public let visibility: [UInt8]
    /// The nodes of the rendering tree.
    public let nodes: [Node]

    /// How each texture is laid onto the faces that use it.
    public let textureInfo: [TextureInfo]

    /// The faces of every model, in the order of the file.
    public let faces: [Face]

    /// Lightmap samples, one byte each, addressed by `Face.lightmapOffset`.
    public let lighting: [UInt8]

    /// The nodes of the collision hulls, which a model's ``Submodel/clipHullRoots`` start from.
    public let clipNodes: [ClipNode]

    /// The leaves of the rendering tree.
    public let leaves: [Leaf]

    /// Face indices referenced by leaves.
    public let markSurfaces: [Int]

    /// The edges: each holds the indices of its two vertices.
    public let edges: [SIMD2<Int>]

    /// Signed edge indices.
    ///
    /// A negative value walks edge `-n` backwards.
    public let surfaceEdges: [Int]
    /// The map's brush models, the world first.
    ///
    /// Model 0 is the world. Others are doors, platforms and other brush entities.
    public let submodels: [Submodel]
    /// The lightmap position of each face, indexed like `faces`.
    public private(set) var surfaceExtents: [SurfaceExtents] = []
    /// File offset of each lump, indexed by `Lump.rawValue`, used to locate validation errors.
    let lumpOffsets: [15 of Int]

    /// The world: model 0.
    public var world: Submodel { submodels[0] }

    /// Creates a map by decoding and validating the contents of a `.bsp` file.
    ///
    /// Every lump is checked for range, overlap and record size. Then every index between records is
    /// checked, both trees are checked for cycles, each face's lightmap extents are computed, and every
    /// visibility row is decoded once. A map that passes needs no bounds checks later.
    ///
    /// ```swift
    /// let map = try BSPMap(data: try Data(contentsOf: url), file: "maps/start.bsp", source: "id1")
    /// ```
    ///
    /// - Parameters:
    ///   - data: The whole file.
    ///   - file: The file's name, used in error messages and kept as ``file``.
    ///   - source: The pack or directory the file came from, kept as ``source``.
    /// - Throws: `MalformedDataError` when the version isn't 29, a lump is out of range or overlaps
    ///   another, a record is malformed, or an index points outside the records it refers to.
    public init(data: Data, file: String, source: String = "memory") throws {
        let lumps = try Self.readLumps(data: data, file: file)
        func reader(for lump: Lump) -> BinaryReader { lumps[lump.rawValue] }
        func records<Record>(_ lump: Lump, _ decode: (inout BinaryReader) throws -> Record) throws -> [Record] {
            var reader = reader(for: lump)
            try reader.require(reader.count.isMultiple(of: lump.recordSize), "partial \(lump.recordSize)-byte record")
            return try (0..<reader.count / lump.recordSize).map { _ in try decode(&reader) }
        }

        self.file = file
        self.source = source
        lumpOffsets = [15 of Int] { lumps[$0].fileOffset }
        entities = try EntityParser.parse(reader(for: .entities))
        planes = try records(.planes, Self.readPlane)
        textures = try Self.decodeTextures(reader(for: .textures))
        vertices = try records(.vertices) { try $0.readVector3() }
        visibility = Array(reader(for: .visibility).bytes)
        nodes = try records(.nodes, Self.readNode)
        textureInfo = try records(.textureInfo, Self.readTextureInfo)
        faces = try records(.faces, Self.readFace)
        lighting = Array(reader(for: .lighting).bytes)
        clipNodes = try records(.clipNodes, Self.readClipNode)
        leaves = try records(.leaves, Self.readLeaf)
        markSurfaces = try records(.markSurfaces) { try $0.readInt(as: UInt16.self) }
        edges = try records(.edges) { SIMD2(try $0.readInt(as: UInt16.self), try $0.readInt(as: UInt16.self)) }
        surfaceEdges = try records(.surfaceEdges) { try $0.readInt(as: Int32.self) }
        submodels = try records(.models, Self.readSubmodel)
        try validateReferences()
        surfaceExtents = try faces.indices.map { try validatedSurfaceExtents(ofFace: $0) }
        try validateVisibility()
    }

    /// Reads the header's fifteen lump ranges.
    ///
    /// Errors point at the header entry holding the bad offset or length.
    ///
    /// - Parameters:
    ///   - data: The whole file.
    ///   - file: The file's name, used in error messages.
    /// - Returns: A reader for each lump, indexed by the lump's raw value.
    /// - Throws: `MalformedDataError` when the version isn't 29, a lump starts inside the header or
    ///   runs past the end of the file, or two lumps overlap.
    private static func readLumps(data: Data, file: String) throws -> [15 of BinaryReader] {
        var header = BinaryReader(data, file: file)
        try header.require(try header.read(Int32.self) == version, "expected BSP version 29")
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

    // MARK: Textures

    /// Decodes the textures lump: a count, a directory of offsets, then the textures themselves.
    ///
    /// An offset of -1 means the texture was missing when the map was compiled. Each texture is taken to
    /// end where the next one starts, or at the end of the lump.
    ///
    /// - Parameter lump: A reader for the whole textures lump, which may be empty.
    /// - Returns: One entry for each directory slot: the texture, or `nil` for -1.
    /// - Throws: `MalformedDataError` when the count or an offset is invalid or a texture is malformed.
    private static func decodeTextures(_ lump: BinaryReader) throws -> [Texture?] {
        guard lump.count > 0 else { return [] }
        var directory = lump
        let count = try directory.readInt(as: Int32.self)
        try directory.validatedCount(count, recordSize: 4)
        // Each entry keeps a reader positioned on it, so a bad offset is reported where it is stored.
        let entries = try (0..<count).map { _ in (reader: directory, offset: try directory.readInt(as: Int32.self)) }
        // Each texture ends where the next one starts, or at the end of the lump.
        let starts = Set(entries.map(\.offset).filter { $0 >= 0 }).sorted()
        let ends = Dictionary(uniqueKeysWithValues: zip(starts, starts.dropFirst() + [lump.count]))
        let directoryEnd = 4 + count * 4
        return try entries.map { entry in
            let offset = entry.offset
            guard offset != -1 else { return nil }
            guard offset >= directoryEnd, let end = ends[offset] else {
                throw entry.reader.error("invalid miptexture offset \(offset)")
            }
            return try decodeTexture(lump.subreader(at: offset, length: end - offset, section: "textures"))
        }
    }

    /// Decodes one texture: its name, size and four mip levels.
    ///
    /// The width and height must be non-zero multiples of 16, and each mip level must lie inside the record.
    ///
    /// - Parameter record: A reader for the texture's bytes, starting at its header.
    /// - Returns: The texture.
    /// - Throws: `MalformedDataError` when the size is invalid or a mip level lies outside the record.
    private static func decodeTexture(_ record: BinaryReader) throws -> Texture {
        var reader = record
        let name = try reader.readFixedLengthString(byteCount: 16)
        let width = try reader.readInt(as: UInt32.self)
        let height = try reader.readInt(as: UInt32.self)
        try reader.require(
            width > 0 && height > 0 && width.isMultiple(of: 16) && height.isMultiple(of: 16),
            "invalid dimensions for \(name)")
        let levelOffsets = try [4 of Int] { _ in try reader.readInt(as: UInt32.self) }
        let headerSize = 40
        let mipLevels = try [4 of [UInt8]] { level in
            let offset = levelOffsets[level]
            let levelWidth = width >> level
            let levelHeight = height >> level
            try reader.require(
                offset >= headerSize && levelWidth <= record.count / levelHeight, "invalid mip \(level) in \(name)")
            let pixels = try record.subreader(
                at: offset, length: levelWidth * levelHeight, section: "textures/\(name)/mip\(level)")
            return Array(pixels.bytes)
        }
        return Texture(name: name, width: width, height: height, mipLevels: mipLevels)
    }
}
