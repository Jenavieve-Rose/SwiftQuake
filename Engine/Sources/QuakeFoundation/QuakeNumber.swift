// SPDX-License-Identifier: GPL-2.0-or-later
// Parsing follows id Software's WinQuake common.c (Q_atof) and the C library's atoi.

/// Reads numbers out of console text the way WinQuake does.
///
/// Quake does not use the C library's `atof`: its own parser reads hexadecimal (`0x1F`), a quoted
/// character (`'A`), and decimals with no exponent. It skips no leading space and accepts no `+` sign.
public enum QuakeNumber {
    /// The value `Q_atof` gives, used for every console variable.
    public static func value(of text: some StringProtocol) -> Float {
        var bytes = Array(text.utf8.prefix { $0 != 0 })[...]
        var sign = 1.0
        if bytes.first == UInt8(ascii: "-") {
            sign = -1
            bytes = bytes.dropFirst()
        }
        if bytes.starts(with: "0x".utf8) || bytes.starts(with: "0X".utf8) {
            return Float(hexadecimalValue(of: bytes.dropFirst(2)) * sign)
        }
        if bytes.first == UInt8(ascii: "'") {
            // The next byte is a C `char`, which is signed on every platform WinQuake shipped on.
            let character = bytes.dropFirst().first.map { Int8(bitPattern: $0) } ?? 0
            return Float(sign * Double(character))
        }
        return Float(decimalValue(of: bytes) * sign)
    }

    /// The value C's `atoi` gives: optional leading space and sign, then decimal digits.
    public static func leadingInteger(of text: some StringProtocol) -> Int {
        var bytes = Array(text.utf8)[...].drop { $0 == 0x20 || (0x09...0x0d).contains($0) }
        var sign = 1
        if let first = bytes.first, first == UInt8(ascii: "-") || first == UInt8(ascii: "+") {
            sign = first == UInt8(ascii: "-") ? -1 : 1
            bytes = bytes.dropFirst()
        }
        var value = 0
        for byte in bytes {
            guard let digit = decimalDigit(byte) else { break }
            // atoi's overflow is undefined behaviour in C; saturating keeps the result defined.
            guard value <= (Int.max - digit) / 10 else { return sign * .max }
            value = value * 10 + digit
        }
        return sign * value
    }

    // Q_atof accumulates in a double and divides once per fractional digit, in this order.
    private static func hexadecimalValue(of digits: ArraySlice<UInt8>) -> Double {
        var value = 0.0
        for byte in digits {
            guard let digit = hexadecimalDigit(byte) else { break }
            value = value * 16 + Double(digit)
        }
        return value
    }

    private static func decimalValue(of bytes: ArraySlice<UInt8>) -> Double {
        var value = 0.0
        var digitCount = 0
        var digitsBeforePoint: Int?
        for byte in bytes {
            if byte == UInt8(ascii: ".") {
                // A second point restarts the fraction, as in the C loop.
                digitsBeforePoint = digitCount
                continue
            }
            guard let digit = decimalDigit(byte) else { break }
            value = value * 10 + Double(digit)
            digitCount += 1
        }
        guard let digitsBeforePoint else { return value }
        while digitCount > digitsBeforePoint {
            value /= 10
            digitCount -= 1
        }
        return value
    }

    private static func decimalDigit(_ byte: UInt8) -> Int? {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) ? Int(byte - UInt8(ascii: "0")) : nil
    }

    private static func hexadecimalDigit(_ byte: UInt8) -> Int? {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): Int(byte - UInt8(ascii: "0"))
        case UInt8(ascii: "a")...UInt8(ascii: "f"): Int(byte - UInt8(ascii: "a")) + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"): Int(byte - UInt8(ascii: "A")) + 10
        default: nil
        }
    }
}
