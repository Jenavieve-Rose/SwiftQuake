// SPDX-License-Identifier: GPL-2.0-or-later
// Tokenization follows id Software's WinQuake COM_Parse and Cmd_TokenizeString.

/// Splits one console line into words the way Quake does.
///
/// Quoted text forms one word. The characters `{ } ( ) ' :` are words on their own.
/// A `//` outside quotes ends the line. Only the first `maximumWordCount` words are kept.
public enum CommandTokenizer {
    /// The most words one line yields, from `MAX_ARGS` in cmd.c.
    ///
    /// Later words are dropped.
    public static let maximumWordCount = 80

    /// The characters that are always a word of their own, as `COM_Parse` treats them.
    private static let singleCharacterWords: Set<UInt8> = Set("{}()':".utf8)
    /// The byte of the double quote that opens and closes a quoted word.
    private static let quote = UInt8(ascii: "\"")
    /// The byte of the slash; two in a row outside quotes start a comment.
    private static let slash = UInt8(ascii: "/")

    /// Returns the words of `line`.
    ///
    /// Words are separated by control characters, spaces and bytes from 128 up (see ``isSeparator(_:)``).
    /// A word that starts with a double quote runs to the next quote, or to the end of the line when there
    /// isn't one, and may contain separators; the quotes aren't kept. The characters `{ } ( ) ' :` are
    /// words by themselves, even inside a longer run of text. A `//` outside quotes ends the line, and a
    /// zero byte also ends it.
    ///
    /// ```swift
    /// CommandTokenizer.words(in: "bind a \"say hi\" // comment")  // ["bind", "a", "say hi"]
    /// CommandTokenizer.words(in: "a{b}")                           // ["a", "{", "b", "}"]
    /// ```
    ///
    /// - Parameter line: One line of console text.
    /// - Returns: The words in order, at most ``maximumWordCount`` of them.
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

    /// Returns `true` if `byte` separates words; otherwise, `false`.
    ///
    /// COM_Parse compares a signed `char` with a space, so control characters, the space and every byte
    /// from 128 up separate words. Outside quotes, non-ASCII text therefore splits apart, as in WinQuake.
    ///
    /// - Parameter byte: One byte of the line's UTF-8 text.
    /// - Returns: Whether the byte, read as a signed value, is 0x20 or less.
    static func isSeparator(_ byte: UInt8) -> Bool {
        Int8(bitPattern: byte) <= 0x20
    }
}
