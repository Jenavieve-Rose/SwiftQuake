// SPDX-License-Identifier: GPL-2.0-or-later
// Layout from id Software's WinQuake modelgen.h (mdl_t, stvert_t, dtriangle_t, trivertx_t).
import Foundation
import QuakeFoundation

/// An animated `.mdl` model: a monster, a weapon or an item.
///
/// An alias model is a fixed mesh of triangles that is drawn in one of many poses. The file holds a
/// header, then the skins, the skin coordinate of each vertex, the triangles, and the frames. Every
/// pose has ``vertexCount`` vertices, and ``textureCoordinates`` has one entry for each, so a
/// triangle's three indices name a position in a pose and a place on the skin at the same time.
///
/// A pose stores each position as three bytes. To get a position in the model's own space, multiply
/// by ``scale`` and add ``origin``.
///
/// ``GameAssets/aliasModel(at:)`` decodes a model from the game's files. Decoding checks every count
/// and index, so code that draws the model needs no bounds checks of its own.
///
/// ```swift
/// let model = try assets.aliasModel(at: "progs/player.mdl")
/// let pose = model.frames[0].poses.element(at: time)
/// let positions = pose.vertices.map { model.scale * SIMD3<Float>($0.position) + model.origin }
/// ```
public struct AliasModel: Sendable {
    /// The version number a `.mdl` file must carry.
    public static let version: Int32 = 6

    /// The tallest skin WinQuake draws, in texels.
    ///
    /// This limit and ``maximumVertexCount`` come from WinQuake's `r_alias.c`, and the software renderer
    /// depends on them. A model that exceeds either one doesn't load.
    public static let maximumSkinHeight = 480

    /// The largest number of vertices a pose may have.
    ///
    /// This limit and ``maximumSkinHeight`` come from WinQuake's `r_alias.c`, and the software renderer
    /// depends on them. A model that exceeds either one doesn't load.
    public static let maximumVertexCount = 2000

    /// The ways the entities that show a model can time its animated frames and skins.
    ///
    /// The value is the header's `synctype` field. It only matters for a frame or a skin that is a
    /// timed sequence (see ``AnimationSequence``). ``SpriteModel`` uses the same type.
    public enum SyncType: Int32, Sendable {
        /// Every entity that shows the model is at the same point of the animation.
        case synchronized = 0

        /// Each entity starts the animation at its own random point, so that neighbours such as a row
        /// of torches don't flicker in step.
        case random = 1

        /// Creates the sync type a model or sprite header asks for.
        ///
        /// WinQuake only tests whether the value is `ST_RAND` (`cl_parse.c`), so every value but 1 means
        /// ``synchronized``. The 2021 remaster's `mg3` has models with other values.
        ///
        /// - Parameter code: The header's `synctype` field.
        init(code: Int32) { self = code == Self.random.rawValue ? .random : .synchronized }
    }

    /// The effects a model gives every entity that shows it, such as a rocket's trail.
    ///
    /// The raw value is the header's `flags` field. All but ``rotates`` make the entity leave a trail of
    /// particles as it moves. When a model sets more than one trail, the client picks one in the order
    /// WinQuake's `CL_RelinkEntities` tests them.
    ///
    /// ```swift
    /// if model.effects.contains(.rotates) { entity.pose.angles.y = spin }
    /// ```
    public struct Effects: OptionSet, Sendable {
        /// The effects as the bits of the header's `flags` field.
        public let rawValue: Int32

        /// Creates a set of effects from the bits of a model's `flags` field.
        ///
        /// - Parameter rawValue: The bits, one for each effect. Bits that name no effect are kept.
        public init(rawValue: Int32) { self.rawValue = rawValue }

        /// A trail of fire and smoke, with a light that follows the entity, as a rocket has.
        public static let rocketTrail = Effects(rawValue: 1 << 0)

        /// A trail of smoke, as a grenade has.
        public static let grenadeTrail = Effects(rawValue: 1 << 1)

        /// A trail of blood, as a gib has.
        public static let bloodTrail = Effects(rawValue: 1 << 2)

        /// A steady spin about the vertical axis, as a weapon or other pickup has.
        public static let rotates = Effects(rawValue: 1 << 3)

        /// A trail that splits to either side, in the colours of the scrag's spit.
        public static let wizardTrail = Effects(rawValue: 1 << 4)

        /// A thin trail of blood, with half as many particles as ``bloodTrail``, as a zombie's thrown
        /// flesh has.
        public static let zombieTrail = Effects(rawValue: 1 << 5)

        /// A trail that splits to either side, in the colours of the death knight's fire.
        public static let knightTrail = Effects(rawValue: 1 << 6)

        /// A short-lived scattered trail, as the vore's missile has.
        public static let vortTrail = Effects(rawValue: 1 << 7)
    }

    /// The place of a vertex on the model's skin.
    ///
    /// A skin shows the model's front on its left half and its back on its right half. A vertex on the
    /// line where the halves meet belongs to both, so it is stored once, with its front position, and
    /// marked as on the seam. A triangle that doesn't face front (see ``Triangle/facesFront``) adds half
    /// the skin's width to ``s`` for each of its seam vertices.
    ///
    /// ```swift
    /// var s = Float(coordinate.s)
    /// if !triangle.facesFront, coordinate.isOnSeam { s += Float(model.skinWidth >> 1) }
    /// ```
    public struct TextureCoordinate: Sendable, Equatable {
        /// A Boolean value that indicates whether the vertex lies on the seam between the skin's front
        /// and back halves.
        public let isOnSeam: Bool

        /// The vertex's horizontal position on the skin, in texels from the left edge.
        public let s: Int

        /// The vertex's vertical position on the skin, in texels from the top edge.
        public let t: Int
    }

    /// A triangle of the model's mesh.
    ///
    /// The mesh is the same in every pose: only the positions of the vertices change.
    public struct Triangle: Sendable, Equatable {
        /// A Boolean value that indicates whether the triangle reads the front half of the skin.
        ///
        /// When this is `false`, the triangle's seam vertices read the back half instead (see
        /// ``TextureCoordinate``).
        public let facesFront: Bool

        /// The triangle's three corners, each an index into a pose's ``Pose/vertices`` and into the
        /// model's ``AliasModel/textureCoordinates``.
        public let vertexIndices: SIMD3<Int>
    }

    /// The model's vertices in one position: a single step of an animation.
    ///
    /// Positions are bytes. A position in the model's own space is `scale * position + origin`, with the
    /// model's ``AliasModel/scale`` and ``AliasModel/origin``.
    public struct Pose: Sendable {
        /// The pose's name in the file, such as `stand1`: up to 16 bytes.
        public let name: String

        /// The smallest position of any vertex on each axis, in the same byte units as the vertices.
        ///
        /// The normal index of a bound means nothing.
        public let boundsMinimum: PackedVertex

        /// The largest position of any vertex on each axis, in the same byte units as the vertices.
        ///
        /// The normal index of a bound means nothing.
        public let boundsMaximum: PackedVertex

        /// The position and normal of each vertex: ``AliasModel/vertexCount`` of them.
        public let vertices: [PackedVertex]
    }

    /// A numbered frame of the model: one pose, or a group of poses that plays by itself.
    ///
    /// An entity's frame number is an index into ``AliasModel/frames``. Most frames hold a single pose,
    /// and the game code animates by changing the frame number. A frame that holds a group cycles
    /// through its poses on the client's clock, as a flame does.
    public struct Frame: Sendable {
        /// The smallest position of any vertex in any of the frame's poses, in byte units.
        ///
        /// A single pose's bounds are its own. A group stores bounds for the whole group.
        public let boundsMinimum: PackedVertex

        /// The largest position of any vertex in any of the frame's poses, in byte units.
        ///
        /// A single pose's bounds are its own. A group stores bounds for the whole group.
        public let boundsMaximum: PackedVertex

        /// The frame's pose, or its poses with the time at which each one ends.
        public let poses: AnimationSequence<Pose>
    }

    /// The size of one byte step of a packed position on each axis, in the model's units.
    public let scale: SIMD3<Float>

    /// The position in the model's own space of a packed position of zero.
    ///
    /// The header calls this `scale_origin`.
    public let origin: SIMD3<Float>

    /// The position of the model's eyes, as the header stores it.
    ///
    /// Neither renderer reads it.
    public let eyePosition: SIMD3<Float>

    /// The radius of a sphere around the model's origin that holds every pose, as the header stores it.
    ///
    /// Neither renderer reads it. They cull a model by its frame's bounds instead.
    public let boundingRadius: Float

    /// The average size of the model's triangles, as the header's `size` field stores it.
    ///
    /// The software renderer multiplies it by 1/11, as WinQuake does when it loads a model, to decide how
    /// far away the model must be before it counts as distant.
    public let averageTriangleSize: Float

    /// The width of every skin, in texels: a multiple of 4.
    public let skinWidth: Int

    /// The height of every skin, in texels: at most ``maximumSkinHeight``.
    public let skinHeight: Int

    /// The number of vertices in every pose: at least 1 and at most ``maximumVertexCount``.
    public let vertexCount: Int

    /// How the entities that show the model time its animated frames and skins.
    public let syncType: SyncType

    /// The effects the model gives every entity that shows it.
    public let effects: Effects

    /// The model's skins: at least one.
    ///
    /// Each skin is `skinWidth × skinHeight` palette indices, row by row from the top. An entity's skin
    /// number is an index into this array. A skin can be a timed sequence of images instead of one.
    public let skins: [AnimationSequence<[UInt8]>]

    /// The place of each vertex on the skin: ``vertexCount`` of them.
    public let textureCoordinates: [TextureCoordinate]

    /// The triangles of the mesh: at least one.
    public let triangles: [Triangle]

    /// The model's frames: at least one.
    public let frames: [Frame]

    /// Creates a model from the bytes of a `.mdl` file.
    ///
    /// The file must start with the signature `IDPO` and ``version``. Every count is checked against the
    /// bytes that remain before it is used, and every triangle's indices are checked against
    /// ``vertexCount``.
    ///
    /// ```swift
    /// let model = try AliasModel(data: file.contents, file: "progs/flame.mdl")
    /// ```
    ///
    /// - Parameters:
    ///   - data: The whole file.
    ///   - file: The file's name or path, used only in error messages.
    /// - Throws: `MalformedDataError` when the file is truncated, has the wrong signature or version,
    ///   exceeds WinQuake's limits, or holds a count, index or number that can't be right.
    public init(data: Data, file: String) throws {
        var reader = BinaryReader(data, file: file, section: "alias model")
        try reader.expectSignature("IDPO")
        try reader.require(try reader.read(Int32.self) == Self.version, "expected MDL version 6")
        scale = try reader.readVector3()
        origin = try reader.readVector3()
        boundingRadius = try reader.readFloat()
        eyePosition = try reader.readVector3()
        let skinCount = try reader.readInt(as: Int32.self)
        skinWidth = try reader.readInt(as: Int32.self)
        skinHeight = try reader.readInt(as: Int32.self)
        vertexCount = try reader.readInt(as: Int32.self)
        let triangleCount = try reader.readInt(as: Int32.self)
        let frameCount = try reader.readInt(as: Int32.self)
        syncType = SyncType(code: try reader.read(Int32.self))
        effects = Effects(rawValue: try reader.read(Int32.self))
        averageTriangleSize = try reader.readFloat()

        try reader.require(
            skinWidth.isMultiple(of: 4) && skinHeight <= Self.maximumSkinHeight
                && vertexCount <= Self.maximumVertexCount,
            "model exceeds WinQuake alias limits")

        skins = try Self.readSkins(count: skinCount, width: skinWidth, height: skinHeight, from: &reader)
        textureCoordinates = try (0..<reader.validatedCount(vertexCount, recordSize: 12, allowsZero: false)).map { _ in
            TextureCoordinate(
                isOnSeam: try reader.read(Int32.self) != 0,
                s: try reader.readInt(as: Int32.self),
                t: try reader.readInt(as: Int32.self))
        }
        triangles = try Self.readTriangles(count: triangleCount, vertexCount: vertexCount, from: &reader)
        frames = try Self.readFrames(count: frameCount, vertexCount: vertexCount, from: &reader)
    }

    /// Reads the model's skins, each a single image or a timed group of images.
    ///
    /// Each skin starts with a 32-bit flag. After a flag of 0 comes one image. After a flag of 1 come
    /// the number of images, the time at which each one ends, then the images.
    ///
    /// - Parameters:
    ///   - count: The number of skins the header gives, which must be at least 1.
    ///   - width: The width of every skin, in texels.
    ///   - height: The height of every skin, in texels.
    ///   - reader: The reader, at the first skin. It is left just past the last one.
    /// - Returns: The skins in file order.
    /// - Throws: `MalformedDataError` when the size or a count is invalid, or the data ends early.
    private static func readSkins(
        count: Int, width: Int, height: Int, from reader: inout BinaryReader
    ) throws -> [AnimationSequence<[UInt8]>] {
        let pixelCount = try reader.validatedPixelCount(width: width, height: height)
        return try (0..<reader.validatedCount(count, recordSize: pixelCount + 4, allowsZero: false)).map { _ in
            guard try reader.readIsGroup() else {
                return .single(try reader.readByteArray(pixelCount))
            }
            let intervals = try reader.readIntervals(count: reader.readInt(as: Int32.self))
            try reader.validatedCount(intervals.count, recordSize: pixelCount)
            return .sequence(
                try intervals.map { endTime in
                    .init(element: try reader.readByteArray(pixelCount), endTime: endTime)
                })
        }
    }

    /// Reads the model's triangles: a front-facing flag and three vertex indices for each.
    ///
    /// - Parameters:
    ///   - count: The number of triangles the header gives, which must be at least 1.
    ///   - vertexCount: The number of vertices in a pose. Every index must be below it.
    ///   - reader: The reader, at the first triangle. It is left just past the last one.
    /// - Returns: The triangles in file order.
    /// - Throws: `MalformedDataError` when the count is invalid, an index is out of range, or the data
    ///   ends early.
    private static func readTriangles(
        count: Int, vertexCount: Int, from reader: inout BinaryReader
    ) throws -> [Triangle] {
        let vertexRange = 0..<vertexCount
        return try (0..<reader.validatedCount(count, recordSize: 16, allowsZero: false)).map { _ in
            let facesFront = try reader.read(Int32.self) != 0
            let indices = SIMD3(
                try reader.readInt(as: Int32.self),
                try reader.readInt(as: Int32.self),
                try reader.readInt(as: Int32.self))
            try reader.require(
                vertexRange.contains(indices.x) && vertexRange.contains(indices.y) && vertexRange.contains(indices.z),
                "triangle vertex out of range")
            return Triangle(facesFront: facesFront, vertexIndices: indices)
        }
    }

    /// Reads the model's frames, each a single pose or a timed group of poses.
    ///
    /// Each frame starts with a 32-bit flag. After a flag of 0 comes one pose, whose bounds become the
    /// frame's. After a flag of 1 come the number of poses, the group's bounds, the time at which each
    /// pose ends, then the poses.
    ///
    /// - Parameters:
    ///   - count: The number of frames the header gives, which must be at least 1.
    ///   - vertexCount: The number of vertices in every pose.
    ///   - reader: The reader, at the first frame. It is left just past the last one.
    /// - Returns: The frames in file order.
    /// - Throws: `MalformedDataError` when a count, a time or a normal index is invalid, or the data ends
    ///   early.
    private static func readFrames(
        count: Int, vertexCount: Int, from reader: inout BinaryReader
    ) throws -> [Frame] {
        try (0..<reader.validatedCount(count, recordSize: 4, allowsZero: false)).map { _ in
            guard try reader.readIsGroup() else {
                let pose = try readPose(vertexCount: vertexCount, from: &reader)
                return Frame(boundsMinimum: pose.boundsMinimum, boundsMaximum: pose.boundsMaximum, poses: .single(pose))
            }
            let poseCount = try reader.readInt(as: Int32.self)
            let minimum = try reader.readPackedVertex()
            let maximum = try reader.readPackedVertex()
            let intervals = try reader.readIntervals(count: poseCount)
            try reader.validatedCount(poseCount, recordSize: 24 + vertexCount * 4)
            let poses = try intervals.map { endTime in
                AnimationSequence<Pose>.TimedElement(
                    element: try readPose(vertexCount: vertexCount, from: &reader), endTime: endTime)
            }
            return Frame(boundsMinimum: minimum, boundsMaximum: maximum, poses: .sequence(poses))
        }
    }

    /// Reads one pose: its bounds, its 16-byte name, then its vertices.
    ///
    /// - Parameters:
    ///   - vertexCount: The number of vertices to read.
    ///   - reader: The reader, at the pose's first byte. It is left just past the pose.
    /// - Returns: The pose.
    /// - Throws: `MalformedDataError` when a vertex names a normal outside Quake's table of
    ///   ``PackedVertex/normalCount`` normals, or the data ends early.
    private static func readPose(vertexCount: Int, from reader: inout BinaryReader) throws -> Pose {
        let minimum = try reader.readPackedVertex()
        let maximum = try reader.readPackedVertex()
        let name = try reader.readFixedLengthString(byteCount: 16)
        let vertices = try (0..<reader.validatedCount(vertexCount, recordSize: 4)).map { _ in
            let vertex = try reader.readPackedVertex()
            try reader.require(
                vertex.normalIndex < PackedVertex.normalCount, "invalid alias normal index \(vertex.normalIndex)")
            return vertex
        }
        return Pose(name: name, boundsMinimum: minimum, boundsMaximum: maximum, vertices: vertices)
    }
}
