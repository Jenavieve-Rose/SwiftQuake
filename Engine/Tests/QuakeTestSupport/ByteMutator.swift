// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Testing

extension Tag {
    /// Feeds decoders thousands of mutated inputs (2.0 audit A12.3).
    @Tag public static var fuzz: Tag
}

/// Mutated copies of a valid file, the same sequence on every run, for audit A12.3: each decoder must survive
/// 10,000 of them without a trap.
///
/// A decoder may throw or return nothing; it may not crash.
///
/// A mutator is a small random number generator (SplitMix64) seeded by the test, so a failure can be repeated.
/// ``mutate(_:)`` makes one mutated copy, and ``run(_:count:_:)`` feeds a decoder many of them.
///
/// ```swift
/// var mutator = ByteMutator(seed: 333)
/// let decoded = mutator.run(validFile) { bytes in (try? BSPMap(data: Data(bytes), file: "fuzz.bsp")) != nil }
/// ```
public struct ByteMutator: Sendable {
    /// The values that reach edge cases when written over a 16- or 32-bit field.
    static let interestingWords: [Int64] = [
        0, 1, -1, 2, 15, 16, 255, 256, 32767, 32768, 65535, 65536, 0x7FFF_FFFF, -0x8000_0000,
    ]

    /// The generator's state, advanced by every number drawn.
    private var state: UInt64

    /// Creates a mutator whose sequence of mutations is fixed by `seed`.
    ///
    /// - Parameter seed: The generator's starting state. The same seed gives the same mutations.
    public init(seed: UInt64) {
        state = seed
    }

    /// Returns the next number of the SplitMix64 sequence.
    ///
    /// - Returns: A 64-bit pseudo-random number.
    private mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }

    /// Returns a pseudo-random number below `bound`.
    ///
    /// - Parameter bound: The exclusive upper limit; a bound of 1 or less gives 0.
    /// - Returns: A number from 0 up to but not including `bound`.
    private mutating func below(_ bound: Int) -> Int {
        bound <= 1 ? 0 : Int(next() % UInt64(bound))
    }

    /// Returns `seed` with one to eight mutations.
    ///
    /// Each mutation is one of: a flipped bit, a byte set to 0 or 255 or to a random value, an edge-case word
    /// written over a 16- or 32-bit field, a cut that drops everything from some point on, a dropped or
    /// repeated stretch of up to 64 bytes, or up to 32 random bytes added at the end. An empty input becomes
    /// one random byte first.
    ///
    /// - Parameter seed: The valid file to mutate; it isn't changed.
    /// - Returns: The mutated copy.
    public mutating func mutate(_ seed: [UInt8]) -> [UInt8] {
        var bytes = seed
        for _ in 0...below(8) {
            if bytes.isEmpty {
                bytes = [UInt8(truncatingIfNeeded: next())]
                continue
            }
            let position = below(bytes.count)
            switch below(8) {
            case 0: bytes[position] ^= 1 << UInt8(below(8))
            case 1: bytes[position] = below(2) == 0 ? 0 : 255
            case 2: bytes[position] = UInt8(truncatingIfNeeded: next())
            case 3, 4:
                let word = Self.interestingWords[below(Self.interestingWords.count)]
                let width = below(2) == 0 ? 2 : 4
                for offset in 0..<width where position + offset < bytes.count {
                    bytes[position + offset] = UInt8(truncatingIfNeeded: word >> (8 * offset))
                }
            case 5: bytes.removeSubrange(below(bytes.count + 1)...)
            case 6:
                let end = min(bytes.count, position + 1 + below(64))
                if below(2) == 0 {
                    bytes.removeSubrange(position..<end)
                } else {
                    bytes.insert(contentsOf: bytes[position..<end], at: position)
                }
            default: bytes += (0..<1 + below(32)).map { _ in UInt8(truncatingIfNeeded: next()) }
            }
        }
        return bytes
    }

    /// Runs `decode` on `count` mutations of `seed`, returning how many of them decoded.
    ///
    /// The result is for tests that want to know the fuzzing wasn't vacuous, for example that some mutations
    /// still decode. The call is `@discardableResult` for tests that only need it not to crash.
    ///
    /// - Parameters:
    ///   - seed: The valid file to mutate.
    ///   - count: How many mutated copies to try.
    ///   - decode: Called once for each mutated copy with its bytes; returns `true` if the decoder accepted them.
    /// - Returns: How many calls of `decode` returned `true`.
    @discardableResult
    public mutating func run(_ seed: [UInt8], count: Int = 10_000, _ decode: ([UInt8]) -> Bool) -> Int {
        var decoded = 0
        for _ in 0..<count where decode(mutate(seed)) { decoded += 1 }
        return decoded
    }
}
