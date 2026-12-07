// SPDX-License-Identifier: GPL-2.0-or-later
// Layout from id Software's WinQuake spritegn.h (dsprite_t, dspriteframe_t).
import Foundation
import QuakeFoundation

/// A `.spr` billboard such as an explosion or a torch flame.
public struct SpriteModel: Sendable {
    public static let version: Int32 = 1

    /// How the sprite turns to face the viewer, from `spritegn.h`.
    public enum Orientation: Int32, Sendable {
        case viewParallelUpright = 0
        case facingUpright = 1
        case viewParallel = 2
        case oriented = 3
        case viewParallelOriented = 4
    }

    public struct Frame: Sendable, Equatable {
        /// The top-left corner relative to the sprite's origin, with y pointing up.
        public let origin: SIMD2<Int>
        public let image: IndexedImage
    }

    public let orientation: Orientation
    public let boundingRadius: Float
    public let maximumWidth: Int
    public let maximumHeight: Int
    public let beamLength: Float
    public let syncType: AliasModel.SyncType
    public let frames: [AnimationSequence<Frame>]

    public init(data: Data, file: String) throws {
        var reader = BinaryReader(data, file: file, section: "sprite")
        try reader.expectSignature("IDSP")
        try reader.require(try reader.read(Int32.self) == Self.version, "expected SPR version 1")
        let orientationCode = try reader.read(Int32.self)
        boundingRadius = try reader.readFloat()
        maximumWidth = try reader.readInt(as: Int32.self)
        maximumHeight = try reader.readInt(as: Int32.self)
        let frameCount = try reader.readInt(as: Int32.self)
        beamLength = try reader.readFloat()
        let syncCode = try reader.read(Int32.self)

        guard let orientation = Orientation(rawValue: orientationCode),
            let syncType = AliasModel.SyncType(rawValue: syncCode),
            maximumWidth > 0, maximumHeight > 0
        else { throw reader.error("invalid sprite header") }
        self.orientation = orientation
        self.syncType = syncType

        frames = try (0..<reader.validatedCount(frameCount, recordSize: 4, allowsZero: false)).map { _ in
            guard try reader.readIsGroup() else { return .single(try Self.readFrame(from: &reader)) }
            let intervals = try reader.readIntervals(count: reader.readInt(as: Int32.self))
            try reader.validatedCount(intervals.count, recordSize: 17)
            return .sequence(
                try intervals.map { endTime in .init(element: try Self.readFrame(from: &reader), endTime: endTime) })
        }
    }

    private static func readFrame(from reader: inout BinaryReader) throws -> Frame {
        let origin = SIMD2(try reader.readInt(as: Int32.self), try reader.readInt(as: Int32.self))
        let width = try reader.readInt(as: Int32.self)
        let height = try reader.readInt(as: Int32.self)
        let pixelCount = try reader.validatedPixelCount(width: width, height: height)
        let image = IndexedImage(width: width, height: height, pixels: try reader.readByteArray(pixelCount))
        return Frame(origin: origin, image: image)
    }
}
