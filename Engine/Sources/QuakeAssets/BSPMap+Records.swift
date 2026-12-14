// SPDX-License-Identifier: GPL-2.0-or-later
// Record layouts from id Software's WinQuake bspfile.h (dplane_t, dnode_t, texinfo_t, dface_t, dclipnode_t,
// dleaf_t, dmodel_t) and vkQuake 1.37's bspfile.h and gl_model.c for 2PSB and BSP2 (dl1node_t, dl2node_t,
// dlface_t, dlclipnode_t, dl1leaf_t, dl2leaf_t; Mod_LoadNodes_S, Mod_LoadClipnodes).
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

    /// Reads one node of the rendering tree: a `dnode_t` record, or a BSP2 `dl1node_t` or `dl2node_t`.
    ///
    /// The record holds the plane index, the front and back children, the node's bounds, and the range of faces
    /// that lie on the node. The children and the face range are 16-bit in version 29 and 32-bit in the BSP2
    /// formats; the bounds are 16-bit integers except in ``BSPFormat/bsp2``, where they are floats.
    ///
    /// A version 29 child is read as vkQuake reads it (`Mod_LoadNodes_S`): an unsigned 16-bit value below the
    /// node count is a node, and any other is leaf `65535 - value`. This equals WinQuake's signed reading on
    /// every map of 32,768 nodes or fewer, and lets larger maps address all their nodes. A BSP2 child is a
    /// signed number, where negative values name leaves (see ``BSPChild``).
    ///
    /// - Parameters:
    ///   - reader: A reader positioned at the start of the record; it advances past it.
    ///   - format: The file's layout, which sets the width of the fields.
    ///   - nodeCount: The number of nodes in the lump, used to tell a version 29 node from a leaf.
    /// - Returns: The node.
    /// - Throws: `MalformedDataError` when the data ends early or a floating-point bound isn't finite.
    static func readNode(_ reader: inout BinaryReader, format: BSPFormat, nodeCount: Int) throws -> Node {
        let planeIndex = try reader.readInt(as: Int32.self)
        let children: [2 of BSPChild]
        if format.hasWideIndices {
            children = try [2 of BSPChild] { _ in BSPChild(rawValue: try reader.readInt(as: Int32.self)) }
        } else {
            children = try [2 of BSPChild] { _ in
                let value = try reader.readInt(as: UInt16.self)
                return value < nodeCount ? .node(value) : .leaf(65535 - value)
            }
        }
        return Node(
            planeIndex: planeIndex, front: children[0], back: children[1],
            bounds: format == .bsp2 ? try reader.readFloatBounds() : try reader.readShortBounds(),
            faceRange: format.hasWideIndices
                ? try reader.readRange(startAs: UInt32.self, countAs: UInt32.self)
                : try reader.readRange(startAs: UInt16.self, countAs: UInt16.self))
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

    /// Reads one face of a brush model: a `dface_t` record, or a BSP2 `dlface_t`.
    ///
    /// The record holds the plane index, the side of the plane, the range of surface edges, the texture
    /// info index, four light style bytes and the lightmap offset, where -1 means no lightmap. The BSP2
    /// formats widen the plane, side, edge count and texture info from 16 bits to 32. The styles are returned
    /// as stored; ``Face/withLightStyles(for:)`` applies the profile's rule to them.
    ///
    /// - Parameters:
    ///   - reader: A reader positioned at the start of the record; it advances past it.
    ///   - format: The file's layout, which sets the width of the fields.
    /// - Returns: The face.
    /// - Throws: `MalformedDataError` when the data ends early, the edge range is negative or the
    ///   lightmap offset is below -1.
    static func readFace(_ reader: inout BinaryReader, format: BSPFormat) throws -> Face {
        if format.hasWideIndices {
            return Face(
                planeIndex: try reader.readInt(as: Int32.self),
                isOnBackSide: try reader.read(Int32.self) != 0,
                surfaceEdgeRange: try reader.readRange(startAs: Int32.self, countAs: Int32.self),
                textureInfoIndex: try reader.readInt(as: Int32.self),
                lightStyles: try [4 of UInt8] { _ in try reader.readByte() },
                lightmapOffset: try reader.readOptionalOffset())
        }
        return Face(
            planeIndex: try reader.readInt(as: UInt16.self),
            isOnBackSide: try reader.read(Int16.self) != 0,
            surfaceEdgeRange: try reader.readRange(startAs: Int32.self, countAs: Int16.self),
            textureInfoIndex: try reader.readInt(as: Int16.self),
            lightStyles: try [4 of UInt8] { _ in try reader.readByte() },
            lightmapOffset: try reader.readOptionalOffset())
    }

    /// Reads one node of a collision hull: a `dclipnode_t` record, or a BSP2 `dlclipnode_t`.
    ///
    /// The record holds the plane index and the front and back children.
    ///
    /// A version 29 child is read as vkQuake reads it (`Mod_LoadClipnodes`): an unsigned value below the clip node
    /// count is a node, and any other is the contents `value - 65536`. As for nodes, this equals WinQuake's
    /// reading on every map of 32,768 clip nodes or fewer. A BSP2 child is a signed 32-bit number, where
    /// negative values are contents codes.
    ///
    /// - Parameters:
    ///   - reader: A reader positioned at the start of the record; it advances past it.
    ///   - format: The file's layout, which sets the width of the children.
    ///   - clipNodeCount: The number of clip nodes in the lump, used to tell a version 29 node from contents.
    /// - Returns: The clip node.
    /// - Throws: `MalformedDataError` when the data ends early or a child that isn't a node isn't a contents
    ///   code either.
    static func readClipNode(_ reader: inout BinaryReader, format: BSPFormat, clipNodeCount: Int) throws -> ClipNode {
        let planeIndex = try reader.readInt(as: Int32.self)
        let children = try [2 of ClipChild] { _ in
            if format.hasWideIndices { return try reader.readClipChild(as: Int32.self) }
            let value = try reader.readInt(as: UInt16.self)
            return value < clipNodeCount ? .node(value) : try reader.clipContents(value - 65536)
        }
        return ClipNode(planeIndex: planeIndex, front: children[0], back: children[1])
    }

    /// Reads one leaf of the rendering tree: a `dleaf_t` record, or a BSP2 `dl1leaf_t` or `dl2leaf_t`.
    ///
    /// The record holds the contents code, the visibility offset (-1 for none), the bounds, the range of mark
    /// surfaces and four ambient sound levels. The mark surface range is 16-bit in version 29 and 32-bit in the
    /// BSP2 formats; the bounds are 16-bit integers except in ``BSPFormat/bsp2``, where they are floats.
    ///
    /// - Parameters:
    ///   - reader: A reader positioned at the start of the record; it advances past it.
    ///   - format: The layout of the record. Leaves from an external `.vis` file are always
    ///     ``BSPFormat/bsp29``.
    /// - Returns: The leaf.
    /// - Throws: `MalformedDataError` when the data ends early, the contents code is unknown, the visibility
    ///   offset is below -1, or a floating-point bound isn't finite.
    static func readLeaf(_ reader: inout BinaryReader, format: BSPFormat) throws -> Leaf {
        let contentsCode = try reader.read(Int32.self)
        guard let contents = BSPContents(rawValue: contentsCode) else {
            throw reader.error("invalid leaf contents \(contentsCode)")
        }
        return Leaf(
            contents: contents,
            visibilityOffset: try reader.readOptionalOffset(),
            bounds: format == .bsp2 ? try reader.readFloatBounds() : try reader.readShortBounds(),
            markSurfaceRange: format.hasWideIndices
                ? try reader.readRange(startAs: UInt32.self, countAs: UInt32.self)
                : try reader.readRange(startAs: UInt16.self, countAs: UInt16.self),
            ambientLevels: try [4 of UInt8] { _ in try reader.readByte() })
    }

    /// Reads one `dmodel_t` record: a brush model, with model 0 being the world.
    ///
    /// The record holds the bounds, the origin, the root of the rendering tree, the roots of the three
    /// clip hulls, the number of visible leaves and the range of faces. Its layout is the same in every
    /// ``BSPFormat``.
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

    /// Reads a bounding box stored as six floats: the minimum, then the maximum.
    ///
    /// Nodes and leaves store their bounds this way in ``BSPFormat/bsp2``.
    ///
    /// - Returns: The box.
    /// - Throws: `MalformedDataError` when the data ends early or a value isn't finite.
    fileprivate mutating func readFloatBounds() throws -> BSPBounds {
        BSPBounds(minimum: try readVector3(), maximum: try readVector3())
    }

    /// Reads a mark surface or an edge's vertex index: 16 bits in version 29, or 32 in the BSP2 formats.
    ///
    /// - Parameter wide: `true` to read 32 bits (``BSPFormat/hasWideIndices``); `false` to read 16.
    /// - Returns: The index, read as an unsigned number.
    /// - Throws: `MalformedDataError` when the data ends early.
    mutating func readIndex(wide: Bool) throws -> Int {
        wide ? try readInt(as: UInt32.self) : try readInt(as: UInt16.self)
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

    /// Reads a signed clip-hull child: a node index, or a negative contents code.
    ///
    /// A version 29 clip node's children aren't read with this, because their 16 bits are unsigned when they
    /// name a node (see ``BSPMap/readClipNode(_:format:clipNodeCount:)``).
    ///
    /// - Parameter raw: The integer type the child is stored as: 32 bits in a model and in a BSP2 clip node.
    /// - Returns: ``ClipChild/node(_:)`` for a non-negative value; otherwise, ``ClipChild/contents(_:)``.
    /// - Throws: `MalformedDataError` when the data ends early or a negative value isn't a contents code.
    fileprivate mutating func readClipChild<Raw: FixedWidthInteger>(as raw: Raw.Type = Int16.self) throws -> ClipChild {
        let value = try readInt(as: Raw.self)
        if value >= 0 { return .node(value) }
        return try clipContents(value)
    }

    /// Returns the clip-hull child for a contents code.
    ///
    /// - Parameter value: The contents code, such as -2 for solid.
    /// - Returns: ``ClipChild/contents(_:)`` holding the code's ``BSPContents``.
    /// - Throws: `MalformedDataError` at the reader's position when `value` isn't a contents code.
    fileprivate func clipContents(_ value: Int) throws -> ClipChild {
        guard let contents = BSPContents(rawValue: Int32(clamping: value)) else {
            throw error("invalid clip contents \(value)")
        }
        return .contents(contents)
    }
}
