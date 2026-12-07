// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeFoundation
import QuakeTestSupport
import Testing

@Suite("Binary reader")
struct BinaryReaderTests {
    private static func sample() -> Data {
        var builder = ByteBuilder()
        builder.append(signature: "IDPO")
        builder.append(Int32(-2))
        builder.append(Float(1.5))
        builder.append(SIMD3<Float>(1, 2, 3))
        builder.append("e1m1", paddedTo: 8)
        return builder.data
    }

    @Test("Reads little-endian values in order")
    func readsInOrder() throws {
        var reader = BinaryReader(Self.sample(), file: "sample.mdl")
        try reader.expectSignature("IDPO")
        #expect(try reader.read(Int32.self) == -2)
        #expect(try reader.readFloat() == 1.5)
        #expect(try reader.readVector3() == SIMD3(1, 2, 3))
        #expect(try reader.readFixedLengthString(byteCount: 8) == "e1m1")
        #expect(reader.isAtEnd)
    }

    @Test("Errors name the file, section and byte offset")
    func errorsCarryLocation() throws {
        var reader = BinaryReader(Self.sample(), file: "sample.mdl")
        try reader.skip(4)
        let error = #expect(throws: MalformedDataError.self) { try reader.expectSignature("IDSP") }
        #expect(error?.file == "sample.mdl")
        #expect(error?.section == "header")
        #expect(error?.offset == 4)
        #expect(error?.description.hasPrefix("sample.mdl [header, byte 4]") == true)
    }

    @Test("Reading past the end throws instead of trapping")
    func truncation() throws {
        var reader = BinaryReader(Data([1, 2, 3]), file: "short")
        #expect(throws: MalformedDataError.self) { try reader.read(UInt32.self) }
        #expect(throws: MalformedDataError.self) { try reader.readBytes(4) }
        #expect(throws: MalformedDataError.self) { try reader.seek(to: 4) }
        #expect(throws: MalformedDataError.self) { try reader.skip(-1) }
    }

    @Test("Sub-readers are confined to their window and report whole-file offsets")
    func subreaderWindow() throws {
        let reader = BinaryReader(Self.sample(), file: "sample.mdl")
        var lump = try reader.subreader(at: 4, length: 4, section: "lump")
        #expect(lump.count == 4)
        #expect(lump.fileOffset == 4)
        #expect(try lump.read(Int32.self) == -2)
        #expect(lump.isAtEnd)
        #expect(throws: MalformedDataError.self) { try lump.readByte() }
        #expect(throws: MalformedDataError.self) { try reader.subreader(at: 30, length: 8, section: "past end") }
    }

    @Test("Nonfinite floats mark corrupt data")
    func nonfiniteFloat() throws {
        var builder = ByteBuilder()
        builder.append(Float(1))
        builder.append(Float.nan)
        var reader = BinaryReader(builder.data, file: "nan")
        #expect(try reader.readFloat() == 1)
        let error = #expect(throws: MalformedDataError.self) { try reader.readFloat() }
        #expect(error?.offset == 4)
    }

    @Test("Counts must fit the remaining bytes")
    func countValidation() throws {
        let reader = BinaryReader(Data(count: 16), file: "lump")
        #expect(try reader.validatedCount(4, recordSize: 4) == 4)
        #expect(throws: MalformedDataError.self) { try reader.validatedCount(5, recordSize: 4) }
        #expect(throws: MalformedDataError.self) { try reader.validatedCount(-1, recordSize: 4) }
        #expect(throws: MalformedDataError.self) { try reader.validatedCount(0, recordSize: 4, allowsZero: false) }
        #expect(throws: MalformedDataError.self) { try reader.validatedPixelCount(width: 0, height: 4) }
    }
}
