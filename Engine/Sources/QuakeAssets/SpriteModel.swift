// SPDX-License-Identifier: GPL-2.0-or-later
// Layout from id Software's WinQuake spritegn.h (dsprite_t, dspriteframe_t).
import Foundation
import QuakeFoundation

/// A `.spr` billboard such as an explosion or a torch flame.
///
/// A sprite file has a header (orientation, bounding radius, largest frame size, beam length and sync type)
/// and a list of frames. A frame is either one image or a timed group of images, which ``frames`` holds as an
/// ``AnimationSequence``. The renderers draw one image of one frame, as a flat picture that faces the viewer.
///
/// ```swift
/// let sprite = try assets.spriteModel(at: "progs/flame2.spr")
/// let image = sprite.frames[0].element(at: 0.2).image
/// ```
public struct SpriteModel: Sendable {
    /// The only sprite version this decoder accepts.
    public static let version: Int32 = 1

    /// How the sprite turns to face the viewer, from `spritegn.h`.
    ///
    /// The raw value is the number stored in the sprite file's header. The decoder rejects any other value.
    ///
    /// ```swift
    /// if sprite.orientation == .oriented { /* use the entity's angles */ }
    /// ```
    public enum Orientation: Int32, Sendable {
        /// Faces the viewer's view plane, but stays upright.
        case viewParallelUpright = 0

        /// Faces the viewer's position, but stays upright.
        case facingUpright = 1

        /// Faces the viewer's view plane, with no restriction on tilt.
        case viewParallel = 2

        /// Has a fixed orientation given by the entity's angles.
        case oriented = 3

        /// Faces the viewer's view plane, then turns by the entity's angles.
        case viewParallelOriented = 4
    }

    /// One image of a sprite and where it sits relative to the sprite's origin.
    ///
    /// ``SpriteModel/frames`` holds frames inside an ``AnimationSequence``, so a frame group yields several of
    /// these. A renderer places the image so that ``origin`` lands on the sprite's position in the world.
    ///
    /// ```swift
    /// let frame = sprite.frames[0].element(at: time)
    /// let left = frame.origin.x, top = frame.origin.y
    /// ```
    public struct Frame: Sendable, Equatable {
        /// The top-left corner relative to the sprite's origin, with y pointing up.
        public let origin: SIMD2<Int>

        /// The picture's palette indices.
        ///
        /// Index 255 is see-through.
        public let image: IndexedImage
    }

    /// How the sprite turns to face the viewer.
    public let orientation: Orientation

    /// The radius of a sphere that holds every frame, used to decide whether the sprite is visible.
    public let boundingRadius: Float

    /// The width of the widest frame, in pixels.
    public let maximumWidth: Int

    /// The height of the tallest frame, in pixels.
    public let maximumHeight: Int

    /// The `beamlength` field of the header, as stored in the file.
    public let beamLength: Float

    /// Whether entities showing a frame group play it in step or at random offsets.
    public let syncType: AliasModel.SyncType

    /// The sprite's frames, each a single image or a timed group of images.
    public let frames: [AnimationSequence<Frame>]

    /// Creates a sprite from the bytes of a `.spr` file.
    ///
    /// - Parameters:
    ///   - data: The file's contents.
    ///   - file: The file name to report in errors.
    /// - Throws: `MalformedDataError` when the file doesn't start with `IDSP` and version 1, has an unknown
    ///   orientation, a non-positive size or frame count, or is shorter than its frames need.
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
        syncType = AliasModel.SyncType(code: try reader.read(Int32.self))

        guard let orientation = Orientation(rawValue: orientationCode),
            maximumWidth > 0, maximumHeight > 0
        else { throw reader.error("invalid sprite header") }
        self.orientation = orientation

        frames = try (0..<reader.validatedCount(frameCount, recordSize: 4, allowsZero: false)).map { _ in
            guard try reader.readIsGroup() else { return .single(try Self.readFrame(from: &reader)) }
            let intervals = try reader.readIntervals(count: reader.readInt(as: Int32.self))
            try reader.validatedCount(intervals.count, recordSize: 17)
            return .sequence(
                try intervals.map { endTime in .init(element: try Self.readFrame(from: &reader), endTime: endTime) })
        }
    }

    /// Reads one frame: its origin, size and pixels.
    ///
    /// - Parameter reader: A reader positioned at the frame's origin fields.
    /// - Returns: The decoded frame.
    /// - Throws: `MalformedDataError` when the size is invalid or the data ends early.
    private static func readFrame(from reader: inout BinaryReader) throws -> Frame {
        let origin = SIMD2(try reader.readInt(as: Int32.self), try reader.readInt(as: Int32.self))
        let width = try reader.readInt(as: Int32.self)
        let height = try reader.readInt(as: Int32.self)
        let pixelCount = try reader.validatedPixelCount(width: width, height: height)
        let image = IndexedImage(width: width, height: height, pixels: try reader.readByteArray(pixelCount))
        return Frame(origin: origin, image: image)
    }
}
