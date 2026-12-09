// SPDX-License-Identifier: GPL-2.0-or-later

/// The C library's number parsing (`atof`, and `fscanf`'s `%f`) as WinQuake ran it: in the C locale, so a
/// decimal point is always `.` whatever language the player's Mac uses.
///
/// The longest prefix that reads as a decimal number is found here, then converted by Swift's own parser,
/// which never consults the locale and rounds correctly, as `strtod` and `strtof` do.
public enum CLocaleNumbers {
    /// `atof`: the longest leading number, or 0.
    public static func double(_ text: String) -> Double {
        numberPrefix(of: text).flatMap { Double($0) } ?? 0
    }

    /// `fscanf ("%f")` and `strtof` into a float.
    public static func float(_ text: String) -> Float {
        numberPrefix(of: text).flatMap { Float($0) } ?? 0
    }

    /// Leading white space skipped, then `[sign] digits [. digits] [e [sign] digits]`, or `inf`/`nan`;
    /// `nil` when no digit is found.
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

    /// Swift's parsers want a digit on both sides of the point: `.5` becomes `0.5` and `7.` becomes `7.0`.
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
