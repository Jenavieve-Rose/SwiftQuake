// SPDX-License-Identifier: GPL-2.0-or-later
// 2.0 audit A12.3: every image decoder survives 10,000 mutated inputs without a trap.
import CoreGraphics
import Foundation
import ImageIO
import QuakeTestSupport
import Testing
import UniformTypeIdentifiers

@testable import QuakeImages

@Suite("Image fuzzing", .tags(.fuzz))
struct ImageFuzzTests {
    /// A 4 by 4 TGA: true colour, run-length true colour, colour-mapped or grey.
    private static func tga(_ kind: String) -> [UInt8] {
        let (type, bits, mapped): (UInt8, UInt8, Bool) =
            switch kind {
            case "rle": (10, 32, false)
            case "mapped": (1, 8, true)
            case "grey": (3, 8, false)
            default: (2, 24, false)
            }
        var bytes: [UInt8] = [0, mapped ? 1 : 0, type, 0, 0, mapped ? 16 : 0, 0, mapped ? 24 : 0, 0, 0, 0, 0]
        bytes += [4, 0, 4, 0, bits, 0x20]
        if mapped { bytes += (0..<48).map { UInt8($0 * 5) } }
        switch kind {
        case "rle": bytes += [0x87, 10, 20, 30, 255, 0x07] + (0..<32).map { UInt8($0) }
        case "mapped", "grey": bytes += (0..<16).map { UInt8($0) }
        default: bytes += (0..<48).map { UInt8($0 * 3) }
        }
        return bytes
    }

    /// A 4 by 4 picture written by ImageIO as `type`.
    private static func encoded(_ type: UTType) throws -> [UInt8] {
        let pixels = (0..<64).map { UInt8(truncatingIfNeeded: $0 * 4) }
        let provider = try #require(CGDataProvider(data: Data(pixels) as CFData))
        let image = try #require(
            CGImage(
                width: 4, height: 4, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 16,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: 1), provider: provider,
                decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return [UInt8](data as Data)
    }

    @Test("stb_image's TGA", arguments: ["true colour", "rle", "mapped", "grey"])
    func targa(kind: String) {
        var mutator = ByteMutator(seed: UInt64(kind.utf8.count) &* 31)
        mutator.run(Self.tga(kind)) { bytes in
            (try? ImageDecoders.decodeSTB(Data(bytes), file: "fuzz.tga")) != nil
        }
    }

    @Test("PNG and JPEG through ImageIO", arguments: ["png", "jpg"])
    func system(kind: String) throws {
        let seed = try Self.encoded(kind == "png" ? .png : .jpeg)
        var mutator = ByteMutator(seed: kind == "png" ? 89 : 216)
        mutator.run(seed) { bytes in
            (try? ImageDecoders.decodeSTB(Data(bytes), file: "fuzz.\(kind)")) != nil
        }
    }

    @Test("PCX")
    func pcx() {
        var header = [UInt8](repeating: 0, count: 128)
        header[0] = 0x0a
        header[1] = 5
        header[2] = 1
        header[3] = 8
        header[8] = 3  // x max: 4 wide
        header[10] = 3  // y max: 4 high
        header[65] = 1
        header[66] = 4  // bytes per line
        let body: [UInt8] = [0xc4, 7, 1, 2, 3, 4, 0xc8, 9]
        var mutator = ByteMutator(seed: 10)
        mutator.run(header + body + [0x0c] + (0..<768).map { UInt8(truncatingIfNeeded: $0) }) { bytes in
            (try? ImageDecoders.decodePCX(Data(bytes), file: "fuzz.pcx")) != nil
        }
    }

    @Test("LMP")
    func lmp() {
        var mutator = ByteMutator(seed: 8)
        mutator.run([4, 0, 0, 0, 4, 0, 0, 0] + (0..<16).map { UInt8($0) }) { bytes in
            ImageDecoders.decodeLMP(Data(bytes)) != nil
        }
    }
}
