// SPDX-License-Identifier: GPL-2.0-or-later
// Disk layout and loading follow id Software's WinQuake bspfile.h and model.c (Mod_LoadBrushModel).
import Foundation
import QuakeFoundation

/// A `.bsp` level: geometry, textures, lighting, visibility and collision hulls, read from any `BSPFormat`.
///
/// Decoding validates every index, so code that walks the map never needs bounds checks of its own.
public struct BSPMap: Sendable {
    public static let version: Int32 = 29

    /// The fifteen lumps in header order. Each record's size on disk depends on the format.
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
    }

    public let file: String
    public let format: BSPFormat
    /// The rules the map was decoded and validated under.
    public let profile: EngineProfile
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
    /// A `.lit` sidecar's samples, three bytes for each byte of `lighting` (offset `3 * lightmapOffset`).
    /// `nil` when the map has none; the renderers that read `lighting` are unchanged by it.
    public let colouredLighting: [UInt8]?
    /// What `BSPSidecars` gave this map and why any sidecar was refused.
    public let sidecarNotes: [String]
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

    /// Decodes a map under a profile's rules (`BSPMap+Validation.swift`): classic accepts version 29 within
    /// WinQuake's limits, and extended accepts every `BSPFormat` with vkQuake's load rules.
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

    /// Reads the header's fifteen lump ranges. Errors point at the header entry holding the bad offset or length.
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

    private static func requireDisjoint(_ lumps: [BinaryReader]) throws {
        let ordered = lumps.filter { $0.count > 0 }.sorted { $0.fileOffset < $1.fileOffset }
        for (earlier, later) in zip(ordered, ordered.dropFirst()) {
            try later.require(earlier.fileOffset + earlier.count <= later.fileOffset, "overlaps \(earlier.section)")
        }
    }
}
