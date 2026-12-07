// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeFoundation
import Testing

@Suite("Quake numbers")
struct QuakeNumberTests {
    /// Values `Q_atof` returns, also checked against the C engine by the console trace.
    @Test(
        "Q_atof reads decimals, hexadecimal and quoted characters",
        arguments: [
            ("3", Float(3)), ("4.5abc", 4.5), ("-.5.5", -5.5), ("1.2.3", 12.3), ("12.5e3", 12.5),
            ("0x1F", 31), ("0xfF9", 4089), ("-0x10g", -16), ("0x", 0), ("'7", 55), ("-'A", -65), ("'", 0),
            ("  1", 0), ("+4", 0), ("junk", 0), ("", 0), ("-", 0), (".25", 0.25),
        ]
    )
    func quakeFloat(text: String, expected: Float) {
        #expect(QuakeNumber.value(of: text) == expected)
    }

    @Test("A minus sign with nothing after it gives negative zero")
    func negativeZero() {
        #expect(QuakeNumber.value(of: "-").sign == .minus)
    }

    @Test(
        "atoi skips leading space and reads a signed decimal prefix",
        arguments: [("119", 119), ("  -5x", -5), ("+7", 7), ("abc", 0), ("", 0), ("99999999999999999999", Int.max)]
    )
    func cInteger(text: String, expected: Int) {
        #expect(QuakeNumber.leadingInteger(of: text) == expected)
    }
}
