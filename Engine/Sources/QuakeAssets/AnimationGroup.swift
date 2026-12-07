// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeFoundation

/// A skin, frame or sprite image that is either a single item or a timed sequence.
public enum AnimationGroup<Element: Sendable>: Sendable {
    case single(Element)
    /// Items with the cumulative time in seconds at which each one ends.
    case sequence([TimedElement])

    public struct TimedElement: Sendable {
        public let element: Element
        public let endTime: Float
    }

    public var elements: [Element] {
        switch self {
        case .single(let element): [element]
        case .sequence(let items): items.map(\.element)
        }
    }

    /// The item showing at `time`, looping over the sequence's total length.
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
    mutating func readIsGroup() throws -> Bool {
        let flag = try readInt(as: Int32.self)
        try require(flag == 0 || flag == 1, "unknown frame or skin group type \(flag)")
        return flag == 1
    }

    /// Reads a group's cumulative end times, which must be positive.
    mutating func readIntervals(count: Int) throws -> [Float] {
        try validatedCount(count, recordSize: 4, allowsZero: false)
        return try (0..<count).map { _ in
            let interval = try readFloat()
            try require(interval > 0, "nonpositive animation interval")
            return interval
        }
    }

    mutating func readPackedVertex() throws -> SIMD4<UInt8> {
        SIMD4(try readByte(), try readByte(), try readByte(), try readByte())
    }
}
