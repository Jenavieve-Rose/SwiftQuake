// SPDX-License-Identifier: GPL-2.0-or-later
// Disk layout and loading follow id Software's WinQuake bspfile.h and model.c (Mod_LoadBrushModel).
import Foundation
import QuakeFoundation

/// A version 29 `.bsp` level: geometry, textures, lighting, visibility and collision hulls.
///
/// Decoding validates every index, so code that walks the map never needs bounds checks of its own.
public struct BSPMap: Sendable {
    public static let version: Int32 = 29

    /// The fifteen lumps in header order, with each record's size on disk.
    enum Lump: Int, CaseIterable {
        case entities, planes, textures, vertices, visibility, nodes, textureInfo, faces
        case lighting, clipNodes, leaves, markSurfaces, edges, surfaceEdges, models

        static let headerSize = 4 + allCases.count * 8

        var name: String {
            switch self {
            case .textureInfo: "texinfo"
            case .clipNodes: "clipnodes"
            case .markSurfaces: "marksurfaces"
            case .surfaceEdges: "surfedges"
            default: String(describing: self)
            }
        }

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

    public let file: String
    /// The pack or directory the map was loaded from.
    public let source: String
    public let entities: [Entity]
    public let planes: [Plane]
    /// `nil` where the map references a texture the compiler could not find.
    public let textures: [Texture?]
    public let vertices: [SIMD3<Float>]
    /// Run-length compressed potentially-visible sets, one row per leaf.
    public let visibility: [UInt8]
    public let nodes: [Node]
    public let textureInfo: [TextureInfo]
    public let faces: [Face]
    /// Lightmap samples, one byte each, addressed by `Face.lightmapOffset`.
    public let lighting: [UInt8]
    public let clipNodes: [ClipNode]
    public let leaves: [Leaf]
    /// Face indices referenced by leaves.
    public let markSurfaces: [Int]
    public let edges: [SIMD2<Int>]
    /// Signed edge indices. A negative value walks edge `-n` backwards.
    public let surfaceEdges: [Int]
    /// Model 0 is the world. Others are doors, platforms and other brush entities.
    public let submodels: [Submodel]
    /// The lightmap position of each face, indexed like `faces`.
    public private(set) var surfaceExtents: [SurfaceExtents] = []
    /// File offset of each lump, indexed by `Lump.rawValue`, used to locate validation errors.
    let lumpOffsets: [15 of Int]

    public var world: Submodel { submodels[0] }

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

    /// Reads the header's fifteen lump ranges. Errors point at the header entry holding the bad offset or length.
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

    private static func requireDisjoint(_ lumps: [BinaryReader]) throws {
        let ordered = lumps.filter { $0.count > 0 }.sorted { $0.fileOffset < $1.fileOffset }
        for (earlier, later) in zip(ordered, ordered.dropFirst()) {
            try later.require(earlier.fileOffset + earlier.count <= later.fileOffset, "overlaps \(earlier.section)")
        }
    }

    // MARK: Textures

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
