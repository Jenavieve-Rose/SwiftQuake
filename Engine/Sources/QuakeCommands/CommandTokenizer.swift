// SPDX-License-Identifier: GPL-2.0-or-later
// Tokenization follows id Software's WinQuake COM_Parse and Cmd_TokenizeString.

/// Splits one console line into words the way Quake does.
///
/// Quoted text forms one word. The characters `{ } ( ) ' :` are words on their own.
/// A `//` outside quotes ends the line. Only the first `maximumWordCount` words are kept.
public enum CommandTokenizer {
    /// `MAX_ARGS` in cmd.c.
    public static let maximumWordCount = 80

    private static let singleCharacterWords: Set<UInt8> = Set("{}()':".utf8)
    private static let quote = UInt8(ascii: "\"")
    private static let slash = UInt8(ascii: "/")

    public static func words(in line: some StringProtocol) -> [String] {
        let bytes = Array(line.utf8.prefix { $0 != 0 })
        var words: [String] = []
        var index = 0

        while index < bytes.count, words.count < maximumWordCount {
            let byte = bytes[index]
            if isSeparator(byte) {
                index += 1
                continue
            }
            if byte == slash, index + 1 < bytes.count, bytes[index + 1] == slash {
                break
            }

            let word: ArraySlice<UInt8>
            if byte == quote {
                let start = index + 1
                let end = bytes[start...].firstIndex(of: quote) ?? bytes.count
                word = bytes[start..<end]
                index = min(end + 1, bytes.count)
            } else if singleCharacterWords.contains(byte) {
                word = bytes[index...index]
                index += 1
            } else {
                let start = index
                repeat {
                    index += 1
                } while index < bytes.count && !isSeparator(bytes[index])
                    && !singleCharacterWords.contains(bytes[index])
                word = bytes[start..<index]
            }
            words.append(String(decoding: word, as: UTF8.self))
        }
        return words
    }

    /// COM_Parse compares a signed `char` with a space, so control characters, the space and every byte
    /// from 128 up separate words. Outside quotes, non-ASCII text therefore splits apart, as in WinQuake.
    static func isSeparator(_ byte: UInt8) -> Bool {
        Int8(bitPattern: byte) <= 0x20
    }
}
