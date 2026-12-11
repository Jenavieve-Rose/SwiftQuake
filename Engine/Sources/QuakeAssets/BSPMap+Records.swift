// SPDX-License-Identifier: GPL-2.0-or-later
// Record layouts from id Software's WinQuake bspfile.h (dplane_t, dnode_t, texinfo_t, dface_t, dclipnode_t,
// dleaf_t, dmodel_t) and vkQuake 1.37's bspfile.h and gl_model.c for 2PSB and BSP2 (dl1node_t, dl2node_t,
// dlface_t, dlclipnode_t, dl1leaf_t, dl2leaf_t; Mod_LoadNodes_S, Mod_LoadClipnodes).
import QuakeFoundation

extension BSPMap {
    static func readPlane(_ reader: inout BinaryReader) throws -> Plane {
        let normal = try reader.readVector3()
        let distance = try reader.readFloat()
        let kindCode = try reader.read(Int32.self)
        guard let kind = PlaneKind(rawValue: kindCode) else { throw reader.error("invalid plane type \(kindCode)") }
        return Plane(normal: normal, distance: distance, kind: kind)
    }

    /// A version 29 child is read as vkQuake reads it: an unsigned 16-bit value below the node count is a node,
    /// and any other is leaf `65535 - value`. This equals WinQuake's signed reading on every map of 32,768 nodes
    /// or fewer, and lets larger maps address all their nodes.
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

    static func readTextureInfo(_ reader: inout BinaryReader) throws -> TextureInfo {
        TextureInfo(
            sAxis: try reader.readVector4(),
            tAxis: try reader.readVector4(),
            textureIndex: try reader.readInt(as: Int32.self),
            flags: TextureInfo.Flags(rawValue: try reader.read(Int32.self)))
    }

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

    /// A version 29 child is read as vkQuake reads it (`Mod_LoadClipnodes`): an unsigned value below the clip node
    /// count is a node, and any other is the contents `value - 65536`. As for nodes, this equals WinQuake's
    /// reading on every map of 32,768 clip nodes or fewer.
    static func readClipNode(_ reader: inout BinaryReader, format: BSPFormat, clipNodeCount: Int) throws -> ClipNode {
        let planeIndex = try reader.readInt(as: Int32.self)
        let children = try [2 of ClipChild] { _ in
            if format.hasWideIndices { return try reader.readClipChild(as: Int32.self) }
            let value = try reader.readInt(as: UInt16.self)
            return value < clipNodeCount ? .node(value) : try reader.clipContents(value - 65536)
        }
        return ClipNode(planeIndex: planeIndex, front: children[0], back: children[1])
    }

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
    fileprivate mutating func readShortBounds() throws -> BSPBounds {
        func readPoint() throws -> SIMD3<Float> {
            SIMD3(
                Float(try read(Int16.self)),
                Float(try read(Int16.self)),
                Float(try read(Int16.self)))
        }
        return BSPBounds(minimum: try readPoint(), maximum: try readPoint())
    }

    fileprivate mutating func readFloatBounds() throws -> BSPBounds {
        BSPBounds(minimum: try readVector3(), maximum: try readVector3())
    }

    /// A 16-bit mark surface or edge vertex index, or a 32-bit one in the BSP2 formats.
    mutating func readIndex(wide: Bool) throws -> Int {
        wide ? try readInt(as: UInt32.self) : try readInt(as: UInt16.self)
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
        return try clipContents(value)
    }

    fileprivate func clipContents(_ value: Int) throws -> ClipChild {
        guard let contents = BSPContents(rawValue: Int32(clamping: value)) else {
            throw error("invalid clip contents \(value)")
        }
        return .contents(contents)
    }
}
