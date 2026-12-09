// SPDX-License-Identifier: GPL-2.0-or-later
import Testing

@testable import QuakeVM

/// ED_ParseEpair's vector loop (pr_edict.c) copies the value into a 128-byte stack buffer, then reads three
/// numbers, each ending at a space or a NUL that it writes over. A value with fewer than three numbers reads on
/// past its terminator into what the previous vector left there. *Rogue*'s r1m4 has `"mangle" "20"`, which
/// WinQuake reads as the 20 followed by the previous vector's last two numbers; the spawn traces caught it.
@Suite("Vector field parsing")
struct VectorParseTests {
    @Test("Three numbers read as written")
    func threeNumbers() {
        var buffer = [UInt8](repeating: 0, count: 128)
        #expect(EntityFieldParser.parseVector("1.5 -2 300", buffer: &buffer) == SIMD3(1.5, -2, 300))
    }

    @Test("A short vector reads the previous vector's leftovers, as WinQuake's stack buffer does")
    func shortVectorReadsLeftovers() {
        var buffer = [UInt8](repeating: 0, count: 128)
        _ = EntityFieldParser.parseVector("10 20 30", buffer: &buffer)
        #expect(EntityFieldParser.parseVector("20", buffer: &buffer) == SIMD3(20, 20, 30))
        // A longer one overwrites what it covers and leaves the rest.
        _ = EntityFieldParser.parseVector("1000 2000 3000", buffer: &buffer)
        #expect(EntityFieldParser.parseVector("5 6", buffer: &buffer) == SIMD3(5, 6, 0))
    }
}
