// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeFoundation

/// A skin, a frame or a sprite image that is either one item or a timed sequence of items.
///
/// Model files let any skin or frame be a group: several images or poses that play in a loop without
/// the game code changing the frame number. ``AliasModel`` and ``SpriteModel`` decode both forms into
/// this type, so that code which draws a model asks one question: which item shows now?
///
/// A sequence gives each item the time at which it ends, counted in seconds from the start of the
/// loop. The last item's end time is the length of the loop. The decoders never make an empty sequence.
///
/// ```swift
/// let skin = model.skins[0]
/// let pixels = skin.element(at: 0.2)
/// let allImages = skin.elements
/// ```
public enum AnimationSequence<Element: Sendable>: Sendable {
    /// One item that shows all the time.
    case single(Element)

    /// Several items that show in turn, each with the time in seconds from the start of the loop at
    /// which it ends.
    case sequence([TimedElement])

    /// An item of a sequence and the time at which it stops showing.
    ///
    /// The decoders make one for each image or pose of a group. Because end times are cumulative, an
    /// item's own duration is its ``endTime`` minus the ``endTime`` of the item before it. Callers read
    /// these through ``AnimationSequence/sequence(_:)`` or pick one with ``AnimationSequence/element(at:)``.
    ///
    /// ```swift
    /// if case .sequence(let items) = skin {
    ///     let loopLength = items[items.count - 1].endTime
    /// }
    /// ```
    public struct TimedElement: Sendable {
        /// The image or pose that shows.
        public let element: Element

        /// The time at which the item ends, in seconds from the start of the loop.
        ///
        /// The time is cumulative: an item shows from the end time of the item before it, or from 0 for
        /// the first item, until its own end time.
        public let endTime: Float
    }

    /// The items without their times, in order: one for a single item.
    public var elements: [Element] {
        switch self {
        case .single(let element): [element]
        case .sequence(let items): items.map(\.element)
        }
    }

    /// Returns the item that shows at `time`, looping over the sequence's total length.
    ///
    /// A single item shows at every time. For a sequence, `time` is reduced to its remainder after
    /// dividing by the last item's end time, and the result is the first item that ends after that
    /// remainder. The renderers use their own variant, which adds an entity's sync offset and computes in
    /// single precision as WinQuake does.
    ///
    /// ```swift
    /// // A skin group whose two images end at 0.1 and 0.3 seconds.
    /// skin.element(at: 0.2)   // the second image
    /// skin.element(at: 0.35)  // the first image again: 0.35 is 0.05 into the next loop
    /// ```
    ///
    /// - Parameter time: The time in seconds since the animation started.
    /// - Returns: The item showing at `time`.
    /// - Precondition: A sequence has at least one item.
    public func element(at time: Double) -> Element {
        switch self {
        case .single(let element):
            return element
        case .sequence(let items):
            let total = Double(items.last?.endTime ?? 0)
            guard total > 0 else { return items[0].element }
            let local = time.truncatingRemainder(dividingBy: total)
            return items.first { local < Double($0.endTime) }?.element ?? items[items.count - 1].element
        }
    }
}

extension BinaryReader {
    /// Reads the 32-bit flag that says whether a single item or a group follows.
    ///
    /// Model files put this flag before every skin and every frame: 0 for a single item and 1 for a
    /// group.
    ///
    /// - Returns: `true` if a group follows; otherwise, `false`.
    /// - Throws: `MalformedDataError` when the flag is neither 0 nor 1, or the data ends early.
    mutating func readIsGroup() throws -> Bool {
        let flag = try readInt(as: Int32.self)
        try require(flag == 0 || flag == 1, "unknown frame or skin group type \(flag)")
        return flag == 1
    }

    /// Reads the end times of a group's items: one 32-bit float for each.
    ///
    /// The times are cumulative, in seconds from the start of the loop, and each must be above zero.
    ///
    /// - Parameter count: The number of items in the group, which must be at least 1.
    /// - Returns: The end time of each item, in order.
    /// - Throws: `MalformedDataError` when `count` is below 1 or more than the remaining bytes can hold,
    ///   or a time isn't a finite number above zero.
    mutating func readIntervals(count: Int) throws -> [Float] {
        try validatedCount(count, recordSize: 4, allowsZero: false)
        return try (0..<count).map { _ in
            let interval = try readFloat()
            try require(interval > 0, "nonpositive animation interval")
            return interval
        }
    }
}
