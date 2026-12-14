// SPDX-License-Identifier: GPL-2.0-or-later
// Record layouts from id Software's WinQuake bspfile.h (dplane_t, dnode_t, texinfo_t, dface_t,
// dclipnode_t, dleaf_t, dmodel_t).
import QuakeFoundation

extension BSPMap {
    /// Reads one `dplane_t` record: a plane.
    ///
    /// The record is a normal (three floats), a distance (one float) and a 32-bit kind code.
    ///
    /// - Parameter reader: A reader positioned at the start of the record; it advances past it.
    /// - Returns: The plane.
    /// - Throws: `MalformedDataError` when the data ends early or the kind code isn't 0 to 5.
    static func readPlane(_ reader: inout BinaryReader) throws -> Plane {
        let normal = try reader.readVector3()
        let distance = try reader.readFloat()
        let kindCode = try reader.read(Int32.self)
        guard let kind = PlaneKind(rawValue: kindCode) else { throw reader.error("invalid plane type \(kindCode)") }
        return Plane(normal: normal, distance: distance, kind: kind)
    }

    /// Reads one `dnode_t` record: a node of the rendering tree.
    ///
    /// The record holds the plane index, the front and back children (negative values name leaves, see
    /// ``BSPChild``), the node's bounds as 16-bit integers, and the range of faces that lie on the node.
    ///
    /// - Parameter reader: A reader positioned at the start of the record; it advances past it.
    /// - Returns: The node.
    /// - Throws: `MalformedDataError` when the data ends early or the face range is negative.
    static func readNode(_ reader: inout BinaryReader) throws -> Node {
        Node(
            planeIndex: try reader.readInt(as: Int32.self),
            front: BSPChild(rawValue: try reader.readInt(as: Int16.self)),
            back: BSPChild(rawValue: try reader.readInt(as: Int16.self)),
            bounds: try reader.readShortBounds(),
            faceRange: try reader.readRange(startAs: UInt16.self, countAs: UInt16.self))
    }

    /// Reads one `texinfo_t` record: how a texture is laid onto faces.
    ///
    /// The record holds the s and t axes (each a vector with its offset), the index of the texture and
    /// the flags.
    ///
    /// - Parameter reader: A reader positioned at the start of the record; it advances past it.
    /// - Returns: The texture info.
    /// - Throws: `MalformedDataError` when the data ends early.
    static func readTextureInfo(_ reader: inout BinaryReader) throws -> TextureInfo {
        TextureInfo(
            sAxis: try reader.readVector4(),
            tAxis: try reader.readVector4(),
            textureIndex: try reader.readInt(as: Int32.self),
            flags: TextureInfo.Flags(rawValue: try reader.read(Int32.self)))
    }

    /// Reads one `dface_t` record: a face of a brush model.
    ///
    /// The record holds the plane index, the side of the plane, the range of surface edges, the texture
    /// info index, four light style bytes and the lightmap offset, where -1 means no lightmap.
    ///
    /// - Parameter reader: A reader positioned at the start of the record; it advances past it.
    /// - Returns: The face.
    /// - Throws: `MalformedDataError` when the data ends early, the edge range is negative or the
    ///   lightmap offset is below -1.
    static func readFace(_ reader: inout BinaryReader) throws -> Face {
        Face(
            planeIndex: try reader.readInt(as: UInt16.self),
            isOnBackSide: try reader.read(Int16.self) != 0,
            surfaceEdgeRange: try reader.readRange(startAs: Int32.self, countAs: Int16.self),
            textureInfoIndex: try reader.readInt(as: Int16.self),
            lightStyles: try [4 of UInt8] { _ in try reader.readByte() },
            lightmapOffset: try reader.readOptionalOffset())
    }

    /// Reads one `dclipnode_t` record: a node of a collision hull.
    ///
    /// - Parameter reader: A reader positioned at the start of the record; it advances past it.
    /// - Returns: The clip node.
    /// - Throws: `MalformedDataError` when the data ends early or a negative child isn't a contents code.
    static func readClipNode(_ reader: inout BinaryReader) throws -> ClipNode {
        ClipNode(
            planeIndex: try reader.readInt(as: Int32.self),
            front: try reader.readClipChild(),
            back: try reader.readClipChild())
    }

    /// Reads one `dleaf_t` record: a leaf of the rendering tree.
    ///
    /// The record holds the contents code, the visibility offset (-1 for none), the bounds as 16-bit
    /// integers, the range of mark surfaces and four ambient sound levels.
    ///
    /// - Parameter reader: A reader positioned at the start of the record; it advances past it.
    /// - Returns: The leaf.
    /// - Throws: `MalformedDataError` when the data ends early, the contents code is unknown, or an
    ///   offset or range is invalid.
    static func readLeaf(_ reader: inout BinaryReader) throws -> Leaf {
        let contentsCode = try reader.read(Int32.self)
        guard let contents = BSPContents(rawValue: contentsCode) else {
            throw reader.error("invalid leaf contents \(contentsCode)")
        }
        return Leaf(
            contents: contents,
            visibilityOffset: try reader.readOptionalOffset(),
            bounds: try reader.readShortBounds(),
            markSurfaceRange: try reader.readRange(startAs: UInt16.self, countAs: UInt16.self),
            ambientLevels: try [4 of UInt8] { _ in try reader.readByte() })
    }

    /// Reads one `dmodel_t` record: a brush model, with model 0 being the world.
    ///
    /// The record holds the bounds, the origin, the root of the rendering tree, the roots of the three
    /// clip hulls, the number of visible leaves and the range of faces.
    ///
    /// - Parameter reader: A reader positioned at the start of the record; it advances past it.
    /// - Returns: The model.
    /// - Throws: `MalformedDataError` when the data ends early, a clip root is an unknown contents code,
    ///   or the face range is negative.
    static func readSubmodel(_ reader: inout BinaryReader) throws -> Submodel {
        let bounds = BSPBounds(minimum: try reader.readVector3(), maximum: try reader.readVector3())
        let origin = try reader.readVector3()
        let pointHullRoot = BSPChild(rawValue: try reader.readInt(as: Int32.self))
        let clipHullRoots = try [3 of ClipChild] { _ in try reader.readClipChild(as: Int32.self) }
        return Submodel(
            bounds: bounds,
            origin: origin,
            pointHullRoot: pointHullRoot,
            clipHullRoots: clipHullRoots,
            visibleLeafCount: try reader.readInt(as: Int32.self),
            faceRange: try reader.readRange(startAs: Int32.self, countAs: Int32.self))
    }
}

extension BinaryReader {
    /// Reads a bounding box stored as six 16-bit integers: the minimum, then the maximum.
    ///
    /// - Returns: The box, with each component converted to `Float`.
    /// - Throws: `MalformedDataError` when the data ends early.
    fileprivate mutating func readShortBounds() throws -> BSPBounds {
        func readPoint() throws -> SIMD3<Float> {
            SIMD3(
                Float(try read(Int16.self)),
                Float(try read(Int16.self)),
                Float(try read(Int16.self)))
        }
        return BSPBounds(minimum: try readPoint(), maximum: try readPoint())
    }

    /// Reads a start index and a count, and returns the range they describe.
    ///
    /// - Parameters:
    ///   - startAs: The integer type the start is stored as.
    ///   - countAs: The integer type the count is stored as.
    /// - Returns: The range from the start up to the start plus the count.
    /// - Throws: `MalformedDataError` when the data ends early or either value is negative.
    fileprivate mutating func readRange<Start: FixedWidthInteger, Count: FixedWidthInteger>(
        startAs: Start.Type, countAs: Count.Type
    ) throws -> Range<Int> {
        let start = try readInt(as: Start.self)
        let count = try readInt(as: Count.self)
        try require(start >= 0 && count >= 0, "negative record range")
        return start..<start + count
    }

    /// Reads a 32-bit offset where -1 means none.
    ///
    /// - Returns: The offset, or `nil` for -1.
    /// - Throws: `MalformedDataError` when the data ends early or the value is below -1.
    fileprivate mutating func readOptionalOffset() throws -> Int? {
        let offset = try readInt(as: Int32.self)
        try require(offset >= -1, "invalid offset \(offset)")
        return offset == -1 ? nil : offset
    }

    /// Reads a clip-hull child: a node index, or a negative contents code.
    ///
    /// - Parameter raw: The integer type the child is stored as: 16 bits in a clip node, 32 in a model.
    /// - Returns: ``ClipChild/node(_:)`` for a non-negative value; otherwise, ``ClipChild/contents(_:)``.
    /// - Throws: `MalformedDataError` when the data ends early or a negative value isn't a contents code.
    fileprivate mutating func readClipChild<Raw: FixedWidthInteger>(as raw: Raw.Type = Int16.self) throws -> ClipChild {
        let value = try readInt(as: Raw.self)
        if value >= 0 { return .node(value) }
        guard let contents = BSPContents(rawValue: Int32(clamping: value)) else {
            throw error("invalid clip contents \(value)")
        }
        return .contents(contents)
    }
}
