// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeFoundation
import Testing

@Suite("Network messages")
struct NetworkMessageTests {
    @Test("Values round-trip in WinQuake's wire encoding")
    func roundTrip() throws {
        var writer = NetworkMessageWriter()
        writer.write(UInt8(7))
        writer.write(Int16(-1234))
        writer.write(Int32.min)
        writer.writeFloat(-1.25)
        try writer.writeCoordinate(-12.375)
        try writer.writeAngle(270.5)
        try writer.writeString("id1")
        #expect(writer.bytes.prefix(3) == [7, 0x2e, 0xfb])

        var reader = NetworkMessageReader(writer.bytes)
        #expect(try reader.read(UInt8.self) == 7)
        #expect(try reader.read(Int16.self) == -1234)
        #expect(try reader.read(Int32.self) == .min)
        #expect(try reader.readFloat() == -1.25)
        #expect(try reader.readCoordinate() == -12.375)
        #expect(try reader.readAngle() == -90, "Angles are signed bytes on the wire")
        #expect(try reader.readString() == "id1")
        #expect(reader.isAtEnd)
    }

    @Test("A failed read leaves the cursor where it was")
    func failedReadDoesNotConsume() throws {
        var reader = NetworkMessageReader([1, 2])
        #expect(throws: NetworkMessageError.truncated) { try reader.read(Int32.self) }
        #expect(reader.offset == 0)

        var unterminated = NetworkMessageReader(Array("A".utf8))
        #expect(throws: NetworkMessageError.truncated) { try unterminated.readString() }
        #expect(unterminated.offset == 0)
    }

    @Test("Coordinates and angles wrap like the C engine's integer casts")
    func wrapping() throws {
        var writer = NetworkMessageWriter()
        try writer.writeCoordinate(4096)
        try writer.writeAngle(360)
        #expect(writer.bytes == [0, 128, 0])
    }

    @Test("Unrepresentable values are rejected", arguments: [Float.infinity, -.infinity, .nan])
    func rejectsNonfinite(value: Float) {
        var writer = NetworkMessageWriter()
        #expect(throws: NetworkMessageError.unrepresentableValue) { try writer.writeCoordinate(value) }
        #expect(throws: NetworkMessageError.unrepresentableValue) { try writer.writeAngle(value) }
        #expect(writer.bytes.isEmpty)
    }

    @Test("Strings cannot contain the terminator or characters above 255")
    func rejectsUnrepresentableText() {
        var writer = NetworkMessageWriter()
        #expect(throws: NetworkMessageError.unrepresentableValue) { try writer.writeString("a\0b") }
        #expect(throws: NetworkMessageError.unrepresentableValue) { try writer.writeString("€") }
        #expect(writer.bytes.isEmpty)
    }

    @Test("Text is 8-bit: gold and red console characters survive a round trip")
    func eightBitText() throws {
        let coloured = NetworkMessage.text(from: [0x80 | UInt8(ascii: "Q"), UInt8(ascii: "!"), 0xfe])
        var writer = NetworkMessageWriter()
        try writer.writeString(coloured)
        #expect(writer.bytes == [0xd1, 0x21, 0xfe, 0])
        var reader = NetworkMessageReader(writer.bytes)
        #expect(try reader.readString() == coloured)
        #expect(reader.isAtEnd)
    }

    @Test("Byte 255 ends a string, as the signed char -1 does in MSG_ReadString")
    func byte255EndsString() throws {
        var reader = NetworkMessageReader([0x61, 0xff, 0x62, 0])
        #expect(try reader.readString() == "a")
        #expect(try reader.readString() == "b")
        #expect(reader.isAtEnd)
    }

    @Test("Strings longer than 2047 bytes are cut there and the rest is read next")
    func longStringsAreCut() throws {
        let bytes = [UInt8](repeating: UInt8(ascii: "x"), count: NetworkMessage.maximumStringLength + 3) + [0]
        var reader = NetworkMessageReader(bytes)
        #expect(try reader.readString().count == NetworkMessage.maximumStringLength)
        #expect(try reader.readString() == "xxx")
        #expect(reader.isAtEnd)
    }
}
