// SPDX-License-Identifier: GPL-2.0-or-later
// Tokenizing follows id Software's WinQuake common.c (COM_Parse) as used by ED_LoadFromFile.
import Foundation
import QuakeFoundation

/// Parses the entity lump: `{ "key" "value" … }` blocks with `//` comments.
enum EntityParser {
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

    private enum Token: Equatable {
        case openBrace, closeBrace
        case word(String)
    }

    private struct Tokens {
        let text: [UInt8]
        let lump: BinaryReader
        var position = 0

        init(text: [UInt8], lump: BinaryReader) {
            self.text = text
            self.lump = lump
        }

        private var current: UInt8? { position < text.count ? text[position] : nil }

        /// One scalar per byte, as Quake's text is 8-bit: a byte of 0x80 or more (the "gold" characters mods use in
        /// level names and messages) survives to the string table, which stores each scalar back as its byte.
        private static func latin1(_ bytes: ArraySlice<UInt8>) -> String {
            String(String.UnicodeScalarView(bytes.map { Unicode.Scalar($0) }))
        }

        /// The next token, or `nil` at the end of the text or at a NUL terminator.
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

        private mutating func quotedString() throws -> String {
            position += 1
            let start = position
            while let byte = current, byte != UInt8(ascii: "\""), byte != 0 { position += 1 }
            guard current == UInt8(ascii: "\"") else { throw lump.error("unfinished entity string") }
            defer { position += 1 }
            return Self.latin1(text[start..<position])
        }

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
    public static func blocks(in text: [UInt8], file: String) throws -> [BSPMap.Entity] {
        try EntityParser.parse(BinaryReader(Data(text), file: file, section: "entities"))
    }
}
