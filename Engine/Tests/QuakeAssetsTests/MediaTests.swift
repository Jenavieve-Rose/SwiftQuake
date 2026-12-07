// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeAssets
import QuakeTestSupport
import Testing

@Suite("Palettes and pictures")
struct PictureTests {
    @Test("The palette maps indices to RGB")
    func palette() throws {
        var rgb = Data()
        for index in UInt8.min...UInt8.max { rgb.append(contentsOf: [index, 255 - index, index ^ 85]) }
        let palette = try Palette(data: rgb)
        let ramp = Array(UInt8.min...UInt8.max)
        #expect(palette.colors(for: ramp) == ramp.map { SIMD3($0, 255 - $0, $0 ^ 85) })
        expectMalformed(file: "gfx/palette.lmp") { try Palette(data: Data()) }
    }

    @Test("The colormap has 64 light levels")
    func colormap() throws {
        let colormap = try Colormap(data: Data(repeating: 7, count: 64 * 256))
        #expect(colormap.shade(255, lightLevel: 63) == 7)
        #expect(colormap.shade(0, lightLevel: 64) == nil)
        expectMalformed(file: "gfx/colormap.lmp") { try Colormap(data: Data()) }
    }

    @Test("WAD pictures are found by case-insensitive name")
    func wadPictures() throws {
        var picture = ByteBuilder()
        picture.append(Int32(2))
        picture.append(Int32(1))
        picture.append(bytes: [10, 255])

        var wad = ByteBuilder()
        wad.append(signature: "WAD2")
        wad.append(Int32(1))
        wad.append(Int32(12 + picture.count))
        wad.append(bytes: picture.bytes)
        wad.append(Int32(12))
        wad.append(Int32(picture.count))
        wad.append(Int32(picture.count))
        wad.append(bytes: [WADLumpKind.picture.rawValue, 0, 0, 0])
        wad.append("ICON", paddedTo: 16)

        let archive = try WADArchive(data: wad.data, file: "test.wad")
        #expect(try archive.picture(named: "Icon").pixels == [10, 255])
        expectMalformed(file: "test.wad", section: "missing") { try archive.picture(named: "missing") }

        var unknownType = wad.data
        unknownType[unknownType.count - 20] = 69
        expectMalformed(file: "test.wad", section: "directory", offset: unknownType.count - 19) {
            try WADArchive(data: unknownType, file: "test.wad")
        }

        var compressed = wad.data
        compressed[compressed.count - 19] = 1
        expectMalformed(file: "test.wad", section: "directory") { try WADArchive(data: compressed, file: "test.wad") }
        expectMalformed(file: "test.lmp", section: "picture") {
            try IndexedImage(data: picture.data.dropLast(), file: "test.lmp")
        }
    }
}

@Suite("Sound effects")
struct SoundEffectTests {
    private static func chunk(_ name: String, _ contents: [UInt8]) -> [UInt8] {
        var builder = ByteBuilder()
        builder.append(signature: name)
        builder.append(Int32(contents.count))
        builder.append(bytes: contents)
        if !contents.count.isMultiple(of: 2) { builder.append(UInt8(0)) }
        return builder.bytes
    }

    private static func wave(_ chunks: [UInt8]) -> Data {
        var builder = ByteBuilder()
        builder.append(signature: "RIFF")
        builder.append(Int32(4 + chunks.count))
        builder.append(signature: "WAVE")
        builder.append(bytes: chunks)
        return builder.data
    }

    private static func format(bitsPerSample: Int) -> [UInt8] {
        var builder = ByteBuilder()
        builder.append(UInt16(1))
        builder.append(UInt16(1))
        builder.append(Int32(11025))
        builder.append(Int32(11025 * bitsPerSample / 8))
        builder.append(UInt16(bitsPerSample / 8))
        builder.append(UInt16(bitsPerSample))
        return chunk("fmt ", builder.bytes)
    }

    private static let samples: [Int16] = [.min, -1, 512, .max]

    private static var loopingChunks: [UInt8] {
        var cue = ByteBuilder()
        cue.append(Int32(1))
        cue.append(bytes: repeatElement(0, count: 20))
        cue.append(Int32(1))
        var list = ByteBuilder()
        list.append(bytes: repeatElement(0, count: 16))
        list.append(Int32(2))
        list.append(signature: "mark")
        return format(bitsPerSample: 16) + chunk("JUNK", [0]) + chunk("cue ", cue.bytes) + chunk("LIST", list.bytes)
    }

    private static func pcm(_ values: [Int16]) -> [UInt8] {
        var builder = ByteBuilder()
        for value in values { builder.append(value) }
        return builder.bytes
    }

    @Test("A cue and mark loop shortens the sound to the end of the loop")
    func loopingSound() throws {
        let sound = try SoundEffect(
            data: Self.wave(Self.loopingChunks + Self.chunk("data", Self.pcm(Self.samples))), file: "test.wav")
        #expect(sound.samples == [.min, -1, 512])
        #expect(sound.loopStart == 1)
        #expect(sound.sampleRate == 11025)
    }

    @Test("8-bit sounds widen to 16 bits, and a trailing INFO list with a bad length is ignored")
    func retailQuirks() throws {
        var tail = ByteBuilder()
        tail.append(signature: "LIST")
        tail.append(UInt32.max)
        tail.append(signature: "INFO")
        let file = Self.wave(Self.format(bitsPerSample: 8) + Self.chunk("data", [0, 128, 255]) + tail.bytes)
        let sound = try SoundEffect(data: file, file: "retail.wav")
        #expect(sound.samples == [.min, 0, 32512])
        #expect(sound.loopStart == nil)
        expectMalformed(file: "bad.wav") { try SoundEffect(data: file.dropLast(), file: "bad.wav") }
    }

    @Test("A loop longer than the data is rejected")
    func loopPastEnd() {
        let file = Self.wave(Self.loopingChunks + Self.chunk("data", Self.pcm([1])))
        expectMalformed(file: "bad.wav") { try SoundEffect(data: file, file: "bad.wav") }
    }
}
