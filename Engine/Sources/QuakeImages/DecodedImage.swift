// SPDX-License-Identifier: GPL-2.0-or-later
// The images vkQuake 1.37 reads beside the classic formats (2.0 chunk 12.5): TGA, PNG and JPEG textures and skies,
// PCX, and LMP pictures. Decoders return what vkQuake's `Image_LoadImage` returns, so a capture of either engine's
// pixels can be compared byte for byte.
import Foundation
import QuakeFoundation

/// Decoded pixels: four bytes per pixel (red, green, blue, alpha) or one palette index per pixel.
///
/// The decoders in ``ImageDecoders`` return one, and so does the image lookup in this module. The pixels are
/// stored row by row, and ``format`` says whether each pixel takes four bytes or one, so ``pixels`` holds
/// `width * height * 4` or `width * height` bytes.
///
/// ```swift
/// let image = try ImageDecoders.decodePCX(data, file: "gfx/logo.pcx")
/// let alpha = image.pixels[3]  // The first pixel's alpha, because the format is `.rgba`.
/// ```
public struct DecodedImage: Sendable, Equatable {
    /// How a pixel is stored in ``pixels``.
    ///
    /// The decoders return ``rgba`` for everything except `.lmp` pictures, which are ``indexed`` so that the
    /// caller can apply the palette it wants.
    public enum Format: String, Sendable {
        /// Four bytes a pixel: red, green, blue and alpha.
        case rgba

        /// One byte a pixel: an index into the game's palette, as in a `.lmp` picture.
        case indexed
    }

    /// The image's width, in pixels.
    public let width: Int

    /// The image's height, in pixels.
    public let height: Int

    /// How each pixel is stored in ``pixels``.
    public let format: Format

    /// The pixels, row by row.
    public let pixels: [UInt8]

    /// Creates an image from its size, format and pixels.
    ///
    /// - Parameters:
    ///   - width: The width, in pixels.
    ///   - height: The height, in pixels.
    ///   - format: How `pixels` stores each pixel.
    ///   - pixels: The pixels, row by row. The count must suit `format`; it isn't checked.
    public init(width: Int, height: Int, format: Format, pixels: [UInt8]) {
        self.width = width
        self.height = height
        self.format = format
        self.pixels = pixels
    }
}

/// A byte cursor that reads zero past the end, as stb_image's `stbi__get8` does, so a short file decodes the way
/// vkQuake decodes it instead of failing.
///
/// The TGA and PCX decoders read through one. The position only moves forward (apart from ``skip(_:)``
/// with a negative count, which does nothing), and reads past the end give 0 without stopping.
///
/// ```swift
/// var reader = LenientReader([0x10, 0x01])
/// reader.littleEndian16()  // 0x0110
/// reader.byte()  // 0, past the end
/// ```
struct LenientReader {
    /// The data being read.
    let bytes: [UInt8]

    /// The index of the next byte to read.
    var position = 0

    /// Creates a reader at the start of `bytes`.
    ///
    /// - Parameter bytes: The data to read.
    init(_ bytes: [UInt8]) { self.bytes = bytes }

    /// Reads the next byte and moves on.
    ///
    /// - Returns: The byte, from 0 to 255, or 0 when the position is past the end.
    mutating func byte() -> Int {
        defer { position += 1 }
        return bytes.indices.contains(position) ? Int(bytes[position]) : 0
    }

    /// Reads the next two bytes as a little-endian 16-bit number.
    ///
    /// - Returns: The number, from 0 to 65535; bytes past the end count as 0.
    mutating func littleEndian16() -> Int {
        let low = byte()
        return low | byte() << 8
    }

    /// Moves the position forward over `count` bytes, past the end if need be.
    ///
    /// - Parameter count: The number of bytes to skip. A negative count skips nothing.
    mutating func skip(_ count: Int) { position += max(count, 0) }
}
