// SPDX-License-Identifier: GPL-2.0-or-later
// The images vkQuake 1.37 reads beside the classic formats (2.0 chunk 12.5): TGA, PNG and JPEG textures and skies,
// PCX, and LMP pictures. Decoders return what vkQuake's `Image_LoadImage` returns, so a capture of either engine's
// pixels can be compared byte for byte.
import Foundation
import QuakeFoundation

/// Decoded pixels: four bytes per pixel (red, green, blue, alpha) or one palette index per pixel.
public struct DecodedImage: Sendable, Equatable {
    public enum Format: String, Sendable {
        case rgba, indexed
    }

    public let width: Int
    public let height: Int
    public let format: Format
    public let pixels: [UInt8]

    public init(width: Int, height: Int, format: Format, pixels: [UInt8]) {
        self.width = width
        self.height = height
        self.format = format
        self.pixels = pixels
    }
}

/// A byte cursor that reads zero past the end, as stb_image's `stbi__get8` does, so a short file decodes the way
/// vkQuake decodes it instead of failing.
struct LenientReader {
    let bytes: [UInt8]
    var position = 0

    init(_ bytes: [UInt8]) { self.bytes = bytes }

    mutating func byte() -> Int {
        defer { position += 1 }
        return bytes.indices.contains(position) ? Int(bytes[position]) : 0
    }

    mutating func littleEndian16() -> Int {
        let low = byte()
        return low | byte() << 8
    }

    mutating func skip(_ count: Int) { position += max(count, 0) }
}
