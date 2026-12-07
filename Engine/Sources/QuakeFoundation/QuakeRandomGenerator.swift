// SPDX-License-Identifier: GPL-2.0-or-later

/// The seeded `rand()` that SwiftQuake and its C reference build share, so random choices in
/// QuakeC and client effects happen identically in both engines.
///
/// It is the classic linear congruential generator (multiplier 214013, increment 2531011)
/// returning 15 bits, the same one `Reference/capture.c` installs as `Ref_Rand`.
public struct QuakeRandomGenerator: Sendable, Equatable {
    /// The largest value `next()` returns, C's `RAND_MAX` for this generator.
    public static let maximum = 0x7fff

    public private(set) var state: UInt32
    /// How many values have been drawn, for parity traces.
    public private(set) var drawCount = 0

    public init(seed: UInt32 = 1) {
        state = seed
    }

    /// The next value in `0...maximum`.
    public mutating func next() -> Int {
        state = state &* 214_013 &+ 2_531_011
        drawCount += 1
        return Int(state >> 16) & Self.maximum
    }
}
