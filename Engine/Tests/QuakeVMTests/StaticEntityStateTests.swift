// SPDX-License-Identifier: GPL-2.0-or-later
import Testing

@testable import QuakeVM

/// How a static entity's opacity and size become bytes (`ENTALPHA_ENCODE` and `ENTSCALE_ENCODE` in vkQuake's
/// protocol.h).
@Suite("Static entity state")
struct StaticEntityStateTests {
    @Test(
        "Opacity maps 0...1 onto 1...255, with 0 for the default", arguments: [(0, 0), (1, 255), (0.5, 128), (9, 255)])
    func alpha(value: Float, byte: UInt8) {
        #expect(LevelBuiltins.encodedAlpha(value) == byte)
    }

    @Test(
        "QuakeC's not-a-number and infinite values don't stop the game", arguments: [Float.nan, .infinity, -.infinity])
    func oddNumbers(value: Float) {
        _ = LevelBuiltins.encodedAlpha(value)
        _ = LevelBuiltins.encodedScale(value)
    }
}
