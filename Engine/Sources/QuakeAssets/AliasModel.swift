// SPDX-License-Identifier: GPL-2.0-or-later
// Layout from id Software's WinQuake modelgen.h (mdl_t, stvert_t, dtriangle_t, trivertx_t).
import Foundation
import QuakeFoundation

/// An animated `.mdl` model: monsters, weapons and items.
public struct AliasModel: Sendable {
    public static let version: Int32 = 6
    /// Limits from WinQuake's `r_alias.c`, which the software renderer depends on.
    public static let maximumSkinHeight = 480
    public static let maximumVertexCount = 2000

    public enum SyncType: Int32, Sendable {
        case synchronized = 0
        case random = 1
    }

    /// Effects such as rocket trails, from the model's `flags` field.
    public struct Effects: OptionSet, Sendable {
        public let rawValue: Int32
        public init(rawValue: Int32) { self.rawValue = rawValue }

        public static let rocketTrail = Effects(rawValue: 1 << 0)
        public static let grenadeTrail = Effects(rawValue: 1 << 1)
        public static let bloodTrail = Effects(rawValue: 1 << 2)
        public static let rotates = Effects(rawValue: 1 << 3)
        public static let wizardTrail = Effects(rawValue: 1 << 4)
        public static let zombieTrail = Effects(rawValue: 1 << 5)
        public static let knightTrail = Effects(rawValue: 1 << 6)
        public static let vortTrail = Effects(rawValue: 1 << 7)
    }

    /// A skin texture coordinate. Seam vertices shift by half the skin width on back-facing triangles.
    public struct TextureCoordinate: Sendable, Equatable {
        public let isOnSeam: Bool
        public let s: Int
        public let t: Int
    }

    public struct Triangle: Sendable, Equatable {
        public let facesFront: Bool
        public let vertexIndices: SIMD3<Int>
    }

    /// One posed set of vertices. Positions are bytes scaled by `scale` and offset by `origin`.
    public struct Pose: Sendable {
        public let name: String
        public let boundsMinimum: PackedVertex
        public let boundsMaximum: PackedVertex
        public let vertices: [PackedVertex]
    }

    public struct Frame: Sendable {
        public let boundsMinimum: PackedVertex
        public let boundsMaximum: PackedVertex
        public let poses: AnimationSequence<Pose>
    }

    public let scale: SIMD3<Float>
    public let origin: SIMD3<Float>
    public let eyePosition: SIMD3<Float>
    public let boundingRadius: Float
    /// The value stored on disk. The software renderer uses `averageTriangleSize / 11`.
    public let averageTriangleSize: Float
    public let skinWidth: Int
    public let skinHeight: Int
    public let vertexCount: Int
    public let syncType: SyncType
    public let effects: Effects
    /// Palette-indexed skins, `skinWidth × skinHeight` bytes each.
    public let skins: [AnimationSequence<[UInt8]>]
    public let textureCoordinates: [TextureCoordinate]
    public let triangles: [Triangle]
    public let frames: [Frame]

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
        let syncCode = try reader.read(Int32.self)
        effects = Effects(rawValue: try reader.read(Int32.self))
        averageTriangleSize = try reader.readFloat()

        guard let syncType = SyncType(rawValue: syncCode) else { throw reader.error("unknown sync type \(syncCode)") }
        self.syncType = syncType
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
