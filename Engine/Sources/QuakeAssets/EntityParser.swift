// SPDX-License-Identifier: GPL-2.0-or-later
// Tokenizing follows id Software's WinQuake common.c (COM_Parse) as used by ED_LoadFromFile.
import Foundation
import QuakeFoundation

/// Parses the entity lump: `{ "key" "value" … }` blocks with `//` comments.
///
/// The lump is text. Whitespace and `//` comments between tokens are skipped, and a NUL byte ends the text.
/// A token is a brace, a quoted string, or a bare word that runs up to whitespace or a brace. ``parse(_:)``
/// reads the tokens into one ``BSPMap/Entity`` for each block. ``BSPMap/Entity/blocks(in:file:)`` is the
/// public way in, for text that doesn't come from a map.
///
/// Text is read as 8-bit characters, not UTF-8: every byte of a key or value becomes one Unicode scalar with
/// the same value.
///
/// ```swift
/// let entities = try EntityParser.parse(BinaryReader(Data(text), file: "e1m1.bsp", section: "entities"))
/// ```
enum EntityParser {
    /// Returns the entities in an entity lump.
    ///
    /// - Parameter lump: A reader over the text: a map's entity lump, or the `.ent` sidecar that replaces it
    ///   under the extended profile.
    /// - Returns: One entity for each `{ … }` block, in file order.
    /// - Throws: `MalformedDataError` when a block doesn't start with a brace, ends before its closing brace,
    ///   has a key without a value, or has a string with no closing quote.
    static func parse(_ lump: BinaryReader) throws -> [BSPMap.Entity] {
        var tokens = Tokens(text: Array(lump.bytes), lump: lump)
        var entities: [BSPMap.Entity] = []
        while let opening = try tokens.next() {
            try lump.require(opening == .openBrace, "expected opening entity brace")
            var fields: [BSPMap.Entity.Field] = []
            while true {
                guard let token = try tokens.next() else { throw lump.error("unfinished entity") }
                guard case .word(let key) = token else {
                    if token == .closeBrace { break }
                    throw lump.error("expected entity key")
                }
                guard case .word(let value) = try tokens.next() else { throw lump.error("expected entity value") }
                fields.append(.init(key: key, value: value))
            }
            entities.append(BSPMap.Entity(fields: fields))
        }
        return entities
    }

    /// A piece of entity text.
    ///
    /// ``Tokens/next()`` produces them, and ``parse(_:)`` assembles them into entities.
    private enum Token: Equatable {
        /// The `{` that starts an entity.
        case openBrace

        /// The `}` that ends an entity.
        case closeBrace

        /// A key or a value: the text of a quoted string without its quotes, or a bare word.
        case word(String)
    }

    /// A cursor over the lump's bytes that reads one ``Token`` at a time.
    ///
    /// The cursor only moves forward. ``parse(_:)`` makes one for each lump and calls ``next()`` until it
    /// returns `nil`.
    private struct Tokens {
        /// The lump's bytes.
        let text: [UInt8]

        /// The reader the bytes came from, used to build errors that name the file and section.
        let lump: BinaryReader

        /// The index in ``text`` of the next byte to read.
        var position = 0

        /// Creates a cursor at the start of `text`.
        ///
        /// - Parameters:
        ///   - text: The lump's bytes.
        ///   - lump: The reader the bytes came from.
        init(text: [UInt8], lump: BinaryReader) {
            self.text = text
            self.lump = lump
        }

        /// The byte at ``position``, or `nil` at the end of the text.
        private var current: UInt8? { position < text.count ? text[position] : nil }

        /// Returns 8-bit text as a string with one Unicode scalar for each byte.
        ///
        /// Quake's text is 8-bit. Reading it this way means that a byte of 0x80 or more (the "gold" characters
        /// mods use in level names and messages) survives to the string table, which stores each scalar back as
        /// its byte. Decoding it as UTF-8 would lose those bytes.
        ///
        /// - Parameter bytes: The bytes of a key or value.
        /// - Returns: A string whose scalars have the values of `bytes`, in order.
        private static func latin1(_ bytes: ArraySlice<UInt8>) -> String {
            String(String.UnicodeScalarView(bytes.map { Unicode.Scalar($0) }))
        }

        /// Reads the next token; returns `nil` at the end of the text or at a NUL terminator.
        ///
        /// Before the token it skips spaces and control characters, and `//` comments up to the end of the
        /// line.
        ///
        /// - Returns: The next token, or `nil` when there are no more.
        /// - Throws: `MalformedDataError` when a quoted string has no closing quote.
        mutating func next() throws -> Token? {
            while let byte = current {
                switch byte {
                case 0:
                    return nil
                case ...UInt8(ascii: " "):
                    position += 1
                case UInt8(ascii: "/") where position + 1 < text.count && text[position + 1] == UInt8(ascii: "/"):
                    while let byte = current, byte != UInt8(ascii: "\n") { position += 1 }
                case UInt8(ascii: "{"):
                    position += 1
                    return .openBrace
                case UInt8(ascii: "}"):
                    position += 1
                    return .closeBrace
                case UInt8(ascii: "\""):
                    return .word(try quotedString())
                default:
                    return .word(bareWord())
                }
            }
            return nil
        }

        /// Reads a quoted string, starting at its opening quote.
        ///
        /// - Returns: The text between the quotes. ``position`` ends after the closing quote.
        /// - Throws: `MalformedDataError` when the text or a NUL byte comes before the closing quote.
        private mutating func quotedString() throws -> String {
            position += 1
            let start = position
            while let byte = current, byte != UInt8(ascii: "\""), byte != 0 { position += 1 }
            guard current == UInt8(ascii: "\"") else { throw lump.error("unfinished entity string") }
            defer { position += 1 }
            return Self.latin1(text[start..<position])
        }

        /// Reads a word that isn't in quotes, up to whitespace or a brace.
        ///
        /// - Returns: The word's text.
        private mutating func bareWord() -> String {
            let start = position
            while let byte = current, byte > UInt8(ascii: " "), byte != UInt8(ascii: "{"), byte != UInt8(ascii: "}") {
                position += 1
            }
            return Self.latin1(text[start..<position])
        }
    }
}

extension BSPMap.Entity {
    /// Parses text made of `{ "key" "value" … }` blocks, such as the entities and globals of a saved game.
    ///
    /// ```swift
    /// let blocks = try BSPMap.Entity.blocks(in: Array(#"{ "classname" "worldspawn" }"#.utf8), file: "s0.sav")
    /// blocks[0].className  // "worldspawn"
    /// ```
    ///
    /// - Parameters:
    ///   - text: The text's bytes. A NUL byte ends the text early.
    ///   - file: The name used in errors, such as the saved game's file name.
    /// - Returns: One entity for each block, in order.
    /// - Throws: `MalformedDataError` when the text isn't well formed, naming `file`.
    public static func blocks(in text: [UInt8], file: String) throws -> [BSPMap.Entity] {
        try EntityParser.parse(BinaryReader(Data(text), file: file, section: "entities"))
    }
}
