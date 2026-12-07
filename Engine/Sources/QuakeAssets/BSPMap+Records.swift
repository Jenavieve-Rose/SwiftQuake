// SPDX-License-Identifier: GPL-2.0-or-later
// Record layouts from id Software's WinQuake bspfile.h (dplane_t, dnode_t, texinfo_t, dface_t,
// dclipnode_t, dleaf_t, dmodel_t).
import QuakeFoundation

extension BSPMap {
    static func readPlane(_ reader: inout BinaryReader) throws -> Plane {
        let normal = try reader.readVector3()
        let distance = try reader.readFloat()
        let kindCode = try reader.read(Int32.self)
        guard let kind = PlaneKind(rawValue: kindCode) else { throw reader.error("invalid plane type \(kindCode)") }
        return Plane(normal: normal, distance: distance, kind: kind)
    }

    static func readNode(_ reader: inout BinaryReader) throws -> Node {
        Node(
            planeIndex: try reader.readInt(as: Int32.self),
            front: BSPChild(rawValue: try reader.readInt(as: Int16.self)),
            back: BSPChild(rawValue: try reader.readInt(as: Int16.self)),
            bounds: try reader.readShortBounds(),
            faceRange: try reader.readRange(startAs: UInt16.self, countAs: UInt16.self))
    }

    static func readTextureInfo(_ reader: inout BinaryReader) throws -> TextureInfo {
        TextureInfo(
            sAxis: try reader.readVector4(),
            tAxis: try reader.readVector4(),
            textureIndex: try reader.readInt(as: Int32.self),
            flags: TextureInfo.Flags(rawValue: try reader.read(Int32.self)))
    }

    static func readFace(_ reader: inout BinaryReader) throws -> Face {
        Face(
            planeIndex: try reader.readInt(as: UInt16.self),
            isOnBackSide: try reader.read(Int16.self) != 0,
            surfaceEdgeRange: try reader.readRange(startAs: Int32.self, countAs: Int16.self),
            textureInfoIndex: try reader.readInt(as: Int16.self),
            lightStyles: try [4 of UInt8] { _ in try reader.readByte() },
            lightmapOffset: try reader.readOptionalOffset())
    }

    static func readClipNode(_ reader: inout BinaryReader) throws -> ClipNode {
        ClipNode(
            planeIndex: try reader.readInt(as: Int32.self),
            front: try reader.readClipChild(),
            back: try reader.readClipChild())
    }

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
