// SPDX-License-Identifier: GPL-2.0-or-later
// 2.0 chunk 12.5: decoders that return what vkQuake 1.37's `Image_LoadImage` returns. T12.5 compares every installed
// image, and a generated folder of every TGA, PCX, PNG and LMP kind, with vkQuake itself; these tests pin the rules
// by hand-worked bytes.
import Foundation
import QuakeFoundation
import Testing

@testable import QuakeImages

@Suite("Image decoders")
struct ImageDecoderTests {
    /// An 18-byte TGA header followed by `body`.
    private static func tga(
        type: UInt8, bits: UInt8, width: UInt16 = 2, height: UInt16 = 2, descriptor: UInt8 = 0,
        colormap: (entries: UInt16, bits: UInt8)? = nil, body: [UInt8]
    ) -> [UInt8] {
        var header: [UInt8] = [0, colormap == nil ? 0 : 1, type, 0, 0]
        header += [UInt8(truncatingIfNeeded: colormap?.entries ?? 0), UInt8((colormap?.entries ?? 0) >> 8)]
        header += [colormap?.bits ?? 0, 0, 0, 0, 0]
        header += [UInt8(truncatingIfNeeded: width), UInt8(width >> 8), UInt8(truncatingIfNeeded: height)]
        header += [UInt8(height >> 8), bits, descriptor]
        return header + body
    }

    @Test("A bottom-up true-colour TGA is flipped to top-down and its BGR bytes swapped to RGB")
    func trueColour() throws {
        // Stored rows: bottom (blue, green), then top (red, white), each pixel as B, G, R.
        let bytes = Self.tga(type: 2, bits: 24, body: [255, 0, 0, 0, 255, 0, 0, 0, 255, 255, 255, 255])
        let image = try #require(TGADecoder.decode(bytes))
        #expect(image.pixels == [255, 0, 0, 255, 255, 255, 255, 255, 0, 0, 255, 255, 0, 255, 0, 255])
        let topDown = try #require(
            TGADecoder.decode(Self.tga(type: 2, bits: 24, descriptor: 0x20, body: bytes[18...].map { $0 })))
        #expect(topDown.pixels[0..<4] == [0, 0, 255, 255])
    }

    @Test("A run packet repeats its pixel, a raw packet reads one per pixel")
    func runLength() throws {
        let body: [UInt8] = [0x82, 7] + [0x00, 9]  // three of 7, then one raw 9
        let image = try #require(TGADecoder.decode(Self.tga(type: 11, bits: 8, descriptor: 0x20, body: body)))
        #expect(image.pixels == [7, 7, 7, 255, 7, 7, 7, 255, 7, 7, 7, 255, 9, 9, 9, 255])
    }

    @Test("An index past the palette reads entry 0, as stb_image does")
    func paletteOverrun() throws {
        let palette: [UInt8] = [3, 2, 1, 6, 5, 4]  // two BGR entries
        let image = try #require(
            TGADecoder.decode(
                Self.tga(type: 1, bits: 8, descriptor: 0x20, colormap: (2, 24), body: palette + [0, 1, 2, 200])))
        #expect(image.pixels == [1, 2, 3, 255, 4, 5, 6, 255, 1, 2, 3, 255, 1, 2, 3, 255])
    }

    @Test("A 16-bit TGA pixel is five bits per channel, red highest, scaled by 255 / 31")
    func rgb16() throws {
        let body: [UInt8] = [0xff, 0x7f, 0x1f, 0x00, 0x00, 0x7c, 0x10, 0x42]
        let image = try #require(TGADecoder.decode(Self.tga(type: 2, bits: 16, descriptor: 0x20, body: body)))
        #expect(image.pixels == [255, 255, 255, 255, 0, 0, 255, 255, 255, 0, 0, 255, 131, 131, 131, 255])
    }

    @Test("stb_image refuses a TGA of an image type it does not read")
    func refused() {
        #expect(!TGADecoder.accepts(Self.tga(type: 4, bits: 24, body: [])))
        #expect(!TGADecoder.accepts(Self.tga(type: 2, bits: 24, width: 0, body: [])))
        #expect(throws: MalformedDataError.self) {
            try ImageDecoders.decodeSTB(Data(Self.tga(type: 4, bits: 24, body: [])), file: "x.tga")
        }
    }

    @Test("A short TGA reads zeros past the end instead of failing")
    func shortFile() throws {
        let image = try #require(TGADecoder.decode(Self.tga(type: 2, bits: 24, descriptor: 0x20, body: [1, 2, 3])))
        #expect(image.pixels == [3, 2, 1, 255] + [0, 0, 0, 255] + [0, 0, 0, 255] + [0, 0, 0, 255])
    }

    @Test("A PCX row's padding byte is read and dropped; the palette is the last 768 bytes")
    func pcx() throws {
        var header = [UInt8](repeating: 0, count: 128)
        header[0...3] = [0x0a, 5, 1, 8]
        header[8] = 2  // xmax: three pixels wide
        header[65] = 1
        header[66] = 4  // bytes per line
        let palette = (0..<768).map { UInt8($0 % 256) }
        let image = try ImageDecoders.decodePCX(Data(header + [0xc3, 1, 2] + palette), file: "x.pcx")
        #expect(image.width == 3 && image.height == 1)
        #expect(image.pixels == [3, 4, 5, 255, 3, 4, 5, 255, 3, 4, 5, 255])
        var wrong = header
        wrong[1] = 3
        #expect(throws: MalformedDataError.self) { try ImageDecoders.decodePCX(Data(wrong + palette), file: "x.pcx") }
    }

    @Test("An LMP is used only when its size is exactly eight bytes plus width × height")
    func lmp() {
        let good = Data([2, 0, 0, 0, 1, 0, 0, 0, 9, 8])
        #expect(ImageDecoders.decodeLMP(good) == DecodedImage(width: 2, height: 1, format: .indexed, pixels: [9, 8]))
        #expect(ImageDecoders.decodeLMP(good + [0]) == nil)
        #expect(ImageDecoders.decodeLMP(good.dropLast()) == nil)
    }
}
