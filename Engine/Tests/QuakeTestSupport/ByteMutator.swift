// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Testing

extension Tag {
    /// Feeds decoders thousands of mutated inputs (2.0 audit A12.3).
    @Tag public static var fuzz: Tag
}

/// Mutated copies of a valid file, the same sequence on every run, for audit A12.3: each decoder must survive
/// 10,000 of them without a trap. A decoder may throw or return nothing; it may not crash.
public struct ByteMutator: Sendable {
    /// The values that reach edge cases when written over a 16- or 32-bit field.
    static let interestingWords: [Int64] = [
        0, 1, -1, 2, 15, 16, 255, 256, 32767, 32768, 65535, 65536, 0x7FFF_FFFF, -0x8000_0000,
    ]

    private var state: UInt64

    public init(seed: UInt64) {
        state = seed
    }

    /// SplitMix64.
    private mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }

    private mutating func below(_ bound: Int) -> Int {
        bound <= 1 ? 0 : Int(next() % UInt64(bound))
    }

    /// `seed` with one to eight mutations: flipped bits, bytes set to 0 or 255, edge-case words written over a field,
    /// a cut, a dropped or repeated stretch, or bytes added at the end.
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

    /// Runs `decode` on `count` mutations of `seed`; how many of them decoded.
    @discardableResult
    public mutating func run(_ seed: [UInt8], count: Int = 10_000, _ decode: ([UInt8]) -> Bool) -> Int {
        var decoded = 0
        for _ in 0..<count where decode(mutate(seed)) { decoded += 1 }
        return decoded
    }
}
