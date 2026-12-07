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
    /// File offset of each lump, used to locate validation errors.
    let lumpOffsets: [Lump: Int]

    public var world: Submodel { submodels[0] }

    public init(data: Data, file: String, source: String = "memory") throws {
        var header = BinaryReader(data, file: file)
        try header.require(try header.read(Int32.self) == Self.version, "expected BSP version 29")
        let lumps = try Lump.allCases.map { lump in
            let offset = try header.readInt(as: Int32.self)
            let length = try header.readInt(as: Int32.self)
            try header.require(length == 0 || offset >= Lump.headerSize, "\(lump.name) starts inside the header")
            return try BinaryReader(data, file: file).subreader(at: offset, length: length, section: lump.name)
        }
        try Self.requireDisjoint(lumps)
        func reader(for lump: Lump) -> BinaryReader { lumps[lump.rawValue] }

        func records<Record>(_ lump: Lump, _ decode: (inout BinaryReader) throws -> Record) throws -> [Record] {
            var reader = reader(for: lump)
            try reader.require(reader.count.isMultiple(of: lump.recordSize), "partial \(lump.recordSize)-byte record")
            return try (0..<reader.count / lump.recordSize).map { _ in try decode(&reader) }
        }

        self.file = file
        self.source = source
        lumpOffsets = Dictionary(uniqueKeysWithValues: zip(Lump.allCases, lumps.map(\.fileOffset)))
        entities = try EntityParser.parse(reader(for: .entities))
        planes = try records(.planes) { reader in
            let normal = try reader.readVector3()
            let distance = try reader.readFloat()
            let kindCode = try reader.read(Int32.self)
            guard let kind = Plane.Kind(rawValue: kindCode) else {
                throw reader.error("invalid plane type \(kindCode)")
            }
            return Plane(normal: normal, distance: distance, kind: kind)
        }
        textures = try Self.decodeTextures(reader(for: .textures))
        vertices = try records(.vertices) { try $0.readVector3() }
        visibility = Array(reader(for: .visibility).bytes)
        nodes = try records(.nodes) { reader in
            Node(
                planeIndex: try reader.readInt(as: Int32.self),
                front: BSPChild(rawValue: try reader.readInt(as: Int16.self)),
                back: BSPChild(rawValue: try reader.readInt(as: Int16.self)),
                bounds: try reader.readShortBounds(),
                faceRange: try reader.readRange(startAs: UInt16.self, countAs: UInt16.self))
        }
        textureInfo = try records(.textureInfo) { reader in
            TextureInfo(
                sAxis: try reader.readVector4(),
                tAxis: try reader.readVector4(),
                textureIndex: try reader.readInt(as: Int32.self),
                flags: TextureInfo.Flags(rawValue: try reader.read(Int32.self)))
        }
        faces = try records(.faces) { reader in
            Face(
                planeIndex: try reader.readInt(as: UInt16.self),
                isOnBackSide: try reader.read(Int16.self) != 0,
                surfaceEdgeRange: try reader.readRange(startAs: Int32.self, countAs: Int16.self),
                textureInfoIndex: try reader.readInt(as: Int16.self),
                lightStyles: Array(
                    try reader.readByteArray(Face.maximumLightStyles).prefix { $0 != Face.unusedLightStyle }),
                lightmapOffset: try reader.readOptionalOffset())
        }
        lighting = Array(reader(for: .lighting).bytes)
        clipNodes = try records(.clipNodes) { reader in
            ClipNode(
                planeIndex: try reader.readInt(as: Int32.self),
                front: try reader.readClipChild(),
                back: try reader.readClipChild())
        }
        leaves = try records(.leaves) { reader in
            let contentsCode = try reader.read(Int32.self)
            guard let contents = BSPContents(rawValue: contentsCode) else {
                throw reader.error("invalid leaf contents \(contentsCode)")
            }
            return Leaf(
                contents: contents,
                visibilityOffset: try reader.readOptionalOffset(),
                bounds: try reader.readShortBounds(),
                markSurfaceRange: try reader.readRange(startAs: UInt16.self, countAs: UInt16.self),
                ambientLevels: try reader.readByteArray(Leaf.ambientChannelCount))
        }
        markSurfaces = try records(.markSurfaces) { try $0.readInt(as: UInt16.self) }
        edges = try records(.edges) { SIMD2(try $0.readInt(as: UInt16.self), try $0.readInt(as: UInt16.self)) }
        surfaceEdges = try records(.surfaceEdges) { try $0.readInt(as: Int32.self) }
        submodels = try records(.models) { reader in
            let bounds = BSPBounds(minimum: try reader.readVector3(), maximum: try reader.readVector3())
            let origin = try reader.readVector3()
            let pointHullRoot = BSPChild(rawValue: try reader.readInt(as: Int32.self))
            let clipHullRoots = try (1..<4).map { _ in try reader.readClipChild(as: Int32.self) }
            return Submodel(
                bounds: bounds,
                origin: origin,
                pointHullRoot: pointHullRoot,
                clipHullRoots: clipHullRoots,
                visibleLeafCount: try reader.readInt(as: Int32.self),
                faceRange: try reader.readRange(startAs: Int32.self, countAs: Int32.self))
        }
        try validateReferences()
        surfaceExtents = try faces.indices.map { try validatedSurfaceExtents(ofFace: $0) }
        try validateVisibility()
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
        let offsets = try (0..<count).map { _ in try directory.readInt(as: Int32.self) }
        // Each texture ends where the next one starts, or at the end of the lump.
        let starts = Set(offsets.filter { $0 >= 0 }).sorted()
        let ends = Dictionary(uniqueKeysWithValues: zip(starts, starts.dropFirst() + [lump.count]))
        let directoryEnd = 4 + count * 4
        return try offsets.map { offset in
            guard offset != -1 else { return nil }
            guard offset >= directoryEnd, let end = ends[offset] else {
                throw directory.error("invalid miptexture offset \(offset)")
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
        let levelOffsets = try (0..<Texture.mipLevelCount).map { _ in try reader.readInt(as: UInt32.self) }
        let headerSize = 40
        let mipLevels = try levelOffsets.enumerated().map { level, offset in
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

extension BinaryReader {
    fileprivate mutating func readShortBounds() throws -> BSPBounds {
        func readPoint() throws -> SIMD3<Float> {
            SIMD3(
                Float(try read(Int16.self)),
                Float(try read(Int16.self)),
                Float(try read(Int16.self)))
        }
        return BSPBounds(minimum: try readPoint(), maximum: try readPoint())
    }

    fileprivate mutating func readRange<Start: FixedWidthInteger, Count: FixedWidthInteger>(
        startAs: Start.Type, countAs: Count.Type
    ) throws -> Range<Int> {
        let start = try readInt(as: Start.self)
        let count = try readInt(as: Count.self)
        try require(start >= 0 && count >= 0, "negative record range")
        return start..<start + count
    }

    /// Reads a 32-bit offset where -1 means none.
    fileprivate mutating func readOptionalOffset() throws -> Int? {
        let offset = try readInt(as: Int32.self)
        try require(offset >= -1, "invalid offset \(offset)")
        return offset == -1 ? nil : offset
    }

    fileprivate mutating func readClipChild<Raw: FixedWidthInteger>(as raw: Raw.Type = Int16.self) throws -> ClipChild {
        let value = try readInt(as: Raw.self)
        if value >= 0 { return .node(value) }
        guard let contents = BSPContents(rawValue: Int32(clamping: value)) else {
            throw error("invalid clip contents \(value)")
        }
        return .contents(contents)
    }
}
