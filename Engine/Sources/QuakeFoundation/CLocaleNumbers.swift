// SPDX-License-Identifier: GPL-2.0-or-later

/// The C library's number parsing (`atof`, and `fscanf`'s `%f`) as WinQuake ran it: in the C locale, so a
/// decimal point is always `.` whatever language the player's Mac uses.
///
/// The longest prefix that reads as a decimal number is found here, then converted by Swift's own parser,
/// which never consults the locale and rounds correctly, as `strtod` and `strtof` do.
///
/// Use it wherever WinQuake parsed text with `atof` or `fscanf`, such as console variables, configuration
/// files and entity fields. Text that doesn't start with a number gives 0, as in C, and anything after the
/// number is ignored. The enum has no cases and is never instantiated.
///
/// ```swift
/// CLocaleNumbers.double("  12.5units")  // 12.5
/// CLocaleNumbers.float("abc")           // 0
/// ```
public enum CLocaleNumbers {
    /// Returns the longest number at the start of `text` as a `Double`, or 0 without one, as `atof` does.
    ///
    /// - Parameter text: The text to read. White space before the number is skipped, and text after it is
    ///   ignored.
    /// - Returns: The number as a `Double`, or 0 when `text` doesn't start with one.
    public static func double(_ text: String) -> Double {
        numberPrefix(of: text).flatMap { Double($0) } ?? 0
    }

    /// Returns the longest number at the start of `text` as a `Float`, as `fscanf ("%f")` and `strtof` do.
    ///
    /// - Parameter text: The text to read. White space before the number is skipped, and text after it is
    ///   ignored.
    /// - Returns: The number rounded once to a `Float`, or 0 when `text` doesn't start with one.
    public static func float(_ text: String) -> Float {
        numberPrefix(of: text).flatMap { Float($0) } ?? 0
    }

    /// Returns the part of `text` that reads as a number, after any leading white space.
    ///
    /// A number is `[sign] digits [. digits] [e [sign] digits]`, with at least one digit before the exponent,
    /// or `inf` or `nan` after an optional sign.
    ///
    /// An exponent marker with no digits after it isn't part of the number, so `"1e"` gives `"1"`. The result
    /// is spelled so that Swift's parsers accept it (see `swiftNumber(_:)`).
    ///
    /// - Parameter text: The text to scan.
    /// - Returns: The leading number as text, or `nil` when `text` doesn't start with one.
    static func numberPrefix(of text: String) -> String? {
        let bytes = Array(text.utf8)
        var index = 0
        func skip(while predicate: (UInt8) -> Bool) -> Int {
            let start = index
            while index < bytes.count, predicate(bytes[index]) { index += 1 }
            return index - start
        }
        let isDigit: (UInt8) -> Bool = { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }
        _ = skip { $0 == 0x20 || (0x09...0x0d).contains($0) }
        let start = index
        if index < bytes.count, bytes[index] == UInt8(ascii: "+") || bytes[index] == UInt8(ascii: "-") { index += 1 }
        let word = String(decoding: bytes[index...].prefix(3), as: UTF8.self).lowercased()
        if word == "inf" || word == "nan" {
            return String(decoding: bytes[start..<index], as: UTF8.self) + word
        }
        var digits = skip(while: isDigit)
        if index < bytes.count, bytes[index] == UInt8(ascii: ".") {
            index += 1
            digits += skip(while: isDigit)
        }
        guard digits > 0 else { return nil }
        let mantissaEnd = index
        if index < bytes.count, bytes[index] | 0x20 == UInt8(ascii: "e") {
            index += 1
            if index < bytes.count, bytes[index] == UInt8(ascii: "+") || bytes[index] == UInt8(ascii: "-") {
                index += 1
            }
            if skip(while: isDigit) == 0 { index = mantissaEnd }
        }
        return swiftNumber(String(decoding: bytes[start..<index], as: UTF8.self))
    }

    /// Returns a number respelled with a digit on both sides of the point, as Swift's parsers want it.
    ///
    /// For example, `.5` becomes `0.5` and `7.` becomes `7.0`. The same applies before an exponent, so `7.e2`
    /// becomes `7.0e2`.
    ///
    /// - Parameter text: A number scanned by `numberPrefix(of:)`.
    /// - Returns: The same number with a digit on each side of any decimal point.
    private static func swiftNumber(_ text: String) -> String {
        var prefix = text
        if prefix.hasSuffix(".") { prefix += "0" }
        if let point = prefix.firstIndex(of: "."),
            point == prefix.startIndex || !prefix[prefix.index(before: point)].isNumber
        {
            prefix.insert("0", at: point)
        }
        if let exponent = prefix.firstIndex(where: { $0 == "e" || $0 == "E" }),
            prefix[prefix.index(before: exponent)] == "."
        {
            prefix.insert("0", at: exponent)
        }
        return prefix
    }
}
