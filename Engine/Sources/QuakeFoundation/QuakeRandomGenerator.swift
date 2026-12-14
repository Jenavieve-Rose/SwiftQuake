// SPDX-License-Identifier: GPL-2.0-or-later

/// The seeded `rand()` that SwiftQuake and its C reference build share, so random choices in
/// QuakeC and client effects happen identically in both engines.
///
/// It is the classic linear congruential generator (multiplier 214013, increment 2531011)
/// returning 15 bits, the same one `Reference/capture.c` installs as `Ref_Rand`.
///
/// A generator is a value: copying it copies its place in the sequence, and two generators made with the
/// same seed give the same values. The engine keeps one and passes it `inout` to whatever needs a random
/// number.
///
/// ```swift
/// var random = QuakeRandomGenerator(seed: 1)
/// let radius = Float(200 + (random.next() & 31))
/// ```
public struct QuakeRandomGenerator: Sendable, Equatable {
    /// The largest value `next()` returns, C's `RAND_MAX` for this generator.
    public static let maximum = 0x7fff

    /// The generator's current 32-bit state; the value returned by ``next()`` is its upper bits.
    public private(set) var state: UInt32

    /// How many values have been drawn, for parity traces.
    public private(set) var drawCount = 0

    /// Creates a generator that starts from `seed`.
    ///
    /// - Parameter seed: The initial state. The default, 1, is what the C library starts with.
    public init(seed: UInt32 = 1) {
        state = seed
    }

    /// Returns the next value in `0...maximum` and advances the state.
    ///
    /// The state becomes `state * 214013 + 2531011` (wrapping at 32 bits), and the result is bits 16–30 of
    /// the new state.
    ///
    /// - Returns: A pseudo-random integer from 0 to ``maximum``, inclusive.
    public mutating func next() -> Int {
        state = state &* 214_013 &+ 2_531_011
        drawCount += 1
        return Int(state >> 16) & Self.maximum
    }
}
