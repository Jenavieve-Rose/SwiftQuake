// SPDX-License-Identifier: GPL-2.0-or-later
// Parsing follows id Software's WinQuake common.c (Q_atof) and the C library's atoi.

/// Reads numbers out of console text the way WinQuake does.
///
/// Quake does not use the C library's `atof`: its own parser reads hexadecimal (`0x1F`), a quoted
/// character (`'A`), and decimals with no exponent. It skips no leading space and accepts no `+` sign.
///
/// The type has no cases; it is a namespace for two parsers. ``value(of:)`` follows `Q_atof` and is what
/// console variables and QuakeC use; ``leadingInteger(of:)`` follows the C library's `atoi`, which
/// WinQuake calls for whole numbers such as colours.
///
/// ```swift
/// QuakeNumber.value(of: "0x1F")      // 31
/// QuakeNumber.value(of: "-2.5")      // -2.5
/// QuakeNumber.leadingInteger(of: " 12abc")   // 12
/// ```
public enum QuakeNumber {
    /// Returns the value `Q_atof` gives, used for every console variable.
    ///
    /// The text may start with `-`, then either `0x` and hexadecimal digits, a `'` and one character
    /// (whose signed byte value is the result), or decimal digits with an optional point and no exponent.
    /// Parsing stops at the first character that doesn't fit, so `"12abc"` is 12 and text with no digits
    /// is 0. Text after a zero character is ignored. The sum is accumulated in a `Double` as WinQuake
    /// does, then rounded to `Float`.
    ///
    /// ```swift
    /// let skill = QuakeNumber.value(of: variables["skill"] ?? "1")
    /// ```
    ///
    /// - Parameter text: The text to parse.
    /// - Returns: The number, or 0 when the text doesn't start with one.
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

    /// Returns the value C's `atoi` gives: optional leading space and sign, then decimal digits.
    ///
    /// Parsing stops at the first character that isn't a digit. A value too large for `Int` saturates
    /// to `Int.max` or its negative, where C's behaviour is undefined.
    ///
    /// ```swift
    /// let top = QuakeNumber.leadingInteger(of: "13")   // 13
    /// ```
    ///
    /// - Parameter text: The text to parse.
    /// - Returns: The integer, or 0 when the text has no leading digits.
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

    /// Returns the value of leading hexadecimal digits, as `Q_atof` sums them.
    ///
    /// - Parameter digits: The text after the `0x` prefix.
    /// - Returns: The value of the digits up to the first character that isn't one, or 0.
    private static func hexadecimalValue(of digits: ArraySlice<UInt8>) -> Double {
        var value = 0.0
        for byte in digits {
            guard let digit = hexadecimalDigit(byte) else { break }
            value = value * 16 + Double(digit)
        }
        return value
    }

    /// Returns the value of leading decimal digits with an optional point, as `Q_atof` sums them.
    ///
    /// `Q_atof` accumulates in a double and divides once per fractional digit, in this order.
    ///
    /// - Parameter bytes: The text after any minus sign.
    /// - Returns: The value up to the first character that isn't a digit or a point, or 0.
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

    /// Returns the value of a decimal digit character, or `nil` if `byte` isn't one.
    ///
    /// - Parameter byte: The character's byte.
    /// - Returns: 0 to 9, or `nil`.
    private static func decimalDigit(_ byte: UInt8) -> Int? {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) ? Int(byte - UInt8(ascii: "0")) : nil
    }

    /// Returns the value of a hexadecimal digit character of either case, or `nil` if `byte` isn't one.
    ///
    /// - Parameter byte: The character's byte.
    /// - Returns: 0 to 15, or `nil`.
    private static func hexadecimalDigit(_ byte: UInt8) -> Int? {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): Int(byte - UInt8(ascii: "0"))
        case UInt8(ascii: "a")...UInt8(ascii: "f"): Int(byte - UInt8(ascii: "a")) + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"): Int(byte - UInt8(ascii: "A")) + 10
        default: nil
        }
    }
}
