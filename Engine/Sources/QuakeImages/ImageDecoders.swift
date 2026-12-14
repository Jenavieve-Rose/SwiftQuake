// SPDX-License-Identifier: GPL-2.0-or-later
// The loaders behind vkQuake's `Image_LoadImage`: stb_image for `.png`, `.tga` and `.jpg` (which picks the format
// from the bytes, PNG and JPEG signatures before the TGA header test), `Image_LoadPCX` and `Image_LoadLMP`.
import CoreGraphics
import Foundation
import ImageIO
import QuakeFoundation

/// The decoders for the image formats vkQuake reads beside WinQuake's own.
///
/// Each returns a ``DecodedImage`` that matches what vkQuake's `Image_LoadImage` returns for the same bytes, so
/// a capture of either engine's pixels can be compared byte for byte. The type has no values; it only groups
/// the functions. Callers usually reach them through the image lookup, which picks the decoder from the file's
/// extension.
///
/// ```swift
/// let image = try ImageDecoders.decodeSTB(file.contents, file: "textures/wall.png")
/// ```
public enum ImageDecoders {
    /// Returns the image in `data`, decoded as stb_image does in vkQuake's build (PNG, JPEG and TGA only).
    ///
    /// The format is chosen from the bytes, and the file's extension doesn't matter. The PNG and JPEG
    /// signatures are tested before the TGA header.
    ///
    /// ```swift
    /// let image = try ImageDecoders.decodeSTB(file.contents, file: path)
    /// ```
    ///
    /// - Parameters:
    ///   - data: The file's contents.
    ///   - file: The file's name, for error messages.
    /// - Returns: The decoded image, which is always four bytes a pixel.
    /// - Throws: `MalformedDataError` when the bytes are not a PNG, JPEG or TGA image, or ImageIO can't decode
    ///   a PNG or JPEG.
    public static func decodeSTB(_ data: Data, file: String) throws -> DecodedImage {
        let bytes = [UInt8](data)
        if bytes.starts(with: [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]) || bytes.starts(with: [0xff, 0xd8]) {
            return try decodeSystem(data, file: file)
        }
        guard TGADecoder.accepts(bytes), let image = TGADecoder.decode(bytes) else {
            throw MalformedDataError(file: file, section: "image", offset: 0, reason: "not a PNG, JPEG or TGA image")
        }
        return image
    }

    /// Returns a PNG or JPEG decoded through ImageIO, read as stored.
    ///
    /// There is no colour management. 16-bit samples are reduced to their high byte, grey is expanded to RGB
    /// and missing alpha is set to 255, as stb_image returns four components. Palette images that ImageIO
    /// leaves indexed go through ``expandIndexed(_:samples:file:)``.
    ///
    /// - Parameters:
    ///   - data: The file's contents.
    ///   - file: The file's name, for error messages.
    /// - Returns: The decoded image, in `.rgba` format.
    /// - Throws: `MalformedDataError` when ImageIO can't decode the data, or its sample size or channel
    ///   layout isn't one this reads.
    static func decodeSystem(_ data: Data, file: String) throws -> DecodedImage {
        func failure(_ reason: String) -> MalformedDataError {
            MalformedDataError(file: file, section: "image", offset: 0, reason: reason)
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary),
            let samples = image.dataProvider?.data as Data?
        else { throw failure("ImageIO cannot decode it") }
        let width = image.width
        let height = image.height
        let bytesPerSample = image.bitsPerComponent / 8
        guard [1, 2].contains(bytesPerSample), image.bitsPerPixel % image.bitsPerComponent == 0 else {
            throw failure("unsupported sample size \(image.bitsPerComponent)")
        }
        if image.colorSpace?.model == .indexed { return try expandIndexed(image, samples: samples, file: file) }
        let channels = image.bitsPerPixel / image.bitsPerComponent
        let alpha = image.alphaInfo
        let alphaFirst = [.premultipliedFirst, .first, .noneSkipFirst].contains(alpha)
        let hasAlpha = ![.none, .noneSkipFirst, .noneSkipLast].contains(alpha)
        let colourChannels = channels - (alpha == .none ? 0 : 1)
        guard colourChannels == 1 || colourChannels == 3 else { throw failure("unsupported layout") }
        let bigEndian16 = image.byteOrderInfo != .order16Little
        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        let rowBytes = image.bytesPerRow
        for y in 0..<height {
            for x in 0..<width {
                let base = y * rowBytes + x * channels * bytesPerSample
                func sample(_ channel: Int) -> UInt8 {
                    let offset = samples.startIndex + base + channel * bytesPerSample
                    return bytesPerSample == 1 || bigEndian16 ? samples[offset] : samples[offset + 1]
                }
                let first = alphaFirst ? 1 : 0
                let target = (y * width + x) * 4
                for channel in 0..<3 { rgba[target + channel] = sample(first + (colourChannels == 1 ? 0 : channel)) }
                if hasAlpha { rgba[target + 3] = sample(alphaFirst ? 0 : colourChannels) }
            }
        }
        return DecodedImage(width: width, height: height, format: .rgba, pixels: rgba)
    }

    /// Returns a palette PNG that ImageIO leaves indexed, with each index looked up in the colour table.
    ///
    /// Every pixel is opaque, because ImageIO expands a palette with transparency itself. An index past the
    /// end of the table gives black.
    ///
    /// - Parameters:
    ///   - image: The decoded image, with an 8-bit palette of RGB entries.
    ///   - samples: The image's indices, `bytesPerRow` bytes for each row.
    ///   - file: The file's name, for error messages.
    /// - Returns: The image in `.rgba` format.
    /// - Throws: `MalformedDataError` when the palette isn't 8 bits with RGB entries.
    private static func expandIndexed(_ image: CGImage, samples: Data, file: String) throws -> DecodedImage {
        guard let space = image.colorSpace, image.bitsPerPixel == 8, space.baseColorSpace?.numberOfComponents == 3
        else { throw MalformedDataError(file: file, section: "image", offset: 0, reason: "unsupported palette") }
        let table = space.colorTable ?? []
        let count = table.count / 3
        var rgba = [UInt8](repeating: 255, count: image.width * image.height * 4)
        for y in 0..<image.height {
            for x in 0..<image.width {
                let entry = Int(samples[samples.startIndex + y * image.bytesPerRow + x])
                let target = (y * image.width + x) * 4
                for channel in 0..<3 where entry < count {
                    rgba[target + channel] = table[entry * 3 + channel]
                }
            }
        }
        return DecodedImage(width: image.width, height: image.height, format: .rgba, pixels: rgba)
    }

    /// Returns a PCX picture decoded as vkQuake's `Image_LoadPCX` does.
    ///
    /// The file must be version 5, run-length encoded, with 8 bits in one plane and a 768-byte palette at
    /// the end. Every pixel is opaque. Rows are `bytes_per_line` long and the padding is dropped. A file
    /// that claims a size its bytes can't encode is refused before anything is allocated.
    ///
    /// ```swift
    /// let image = try ImageDecoders.decodePCX(file.contents, file: "gfx/logo.pcx")
    /// ```
    ///
    /// - Parameters:
    ///   - data: The file's contents.
    ///   - file: The file's name, for error messages.
    /// - Returns: The picture, in `.rgba` format.
    /// - Throws: `MalformedDataError` when the file is too short, isn't version 5, has the wrong encoding or
    ///   bit depth, or has an impossible size.
    public static func decodePCX(_ data: Data, file: String) throws -> DecodedImage {
        let bytes = [UInt8](data)
        func failure(_ reason: String) -> MalformedDataError {
            MalformedDataError(file: file, section: "pcx", offset: 0, reason: reason)
        }
        guard bytes.count >= 128 + 768 else { throw failure("is not a valid PCX file") }
        func short(_ offset: Int) -> Int { Int(bytes[offset]) | Int(bytes[offset + 1]) << 8 }
        guard bytes[0] == 0x0a else { throw failure("is not a valid PCX file") }
        guard bytes[1] == 5 else { throw failure("is version \(bytes[1]), should be 5") }
        guard bytes[2] == 1, bytes[3] == 8, bytes[65] == 1 else { throw failure("has wrong encoding or bit depth") }
        let width = short(8) - short(4) + 1
        let height = short(10) - short(6) + 1
        let bytesPerLine = short(66)
        guard width > 0, height > 0 else { throw failure("is not a valid PCX file") }
        // A run byte gives at most 63 pixels for 2 bytes, so a real file's rows fit in 32 times its size. Larger
        // claims could only be decoded from past the end of the file (vkQuake reads whatever follows in the pack,
        // and crashes once `(w * h + 1) * 4` passes 2^31); they are refused before allocating.
        guard height * max(bytesPerLine, width) <= 32 * bytes.count else {
            throw failure("is \(width) by \(height), more than its \(bytes.count) bytes can encode")
        }
        let palette = bytes[(bytes.count - 768)...].map { $0 }
        var reader = LenientReader(bytes)
        reader.skip(128)
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            var x = 0
            while x < bytesPerLine {
                var value = reader.byte()
                var run = 1
                if value >= 0xc0 {
                    run = value & 0x3f
                    value = reader.byte()
                }
                for _ in 0..<run {
                    if x < width {
                        let target = (y * width + x) * 4
                        for channel in 0..<3 { rgba[target + channel] = palette[value * 3 + channel] }
                        rgba[target + 3] = 255
                    }
                    x += 1
                }
            }
        }
        return DecodedImage(width: width, height: height, format: .rgba, pixels: rgba)
    }

    /// Returns a `.lmp` picture decoded as vkQuake's `Image_LoadLMP` does, or `nil` unless the sizes add up exactly.
    ///
    /// The file is a 32-bit little-endian width and height, then one palette index for each pixel.
    ///
    /// ```swift
    /// let picture = ImageDecoders.decodeLMP(file.contents)
    /// ```
    ///
    /// - Parameter data: The file's contents.
    /// - Returns: The picture, in `.indexed` format, or `nil` when the file's length isn't 8 plus the width
    ///   times the height.
    public static func decodeLMP(_ data: Data) -> DecodedImage? {
        let bytes = [UInt8](data)
        guard bytes.count >= 8 else { return nil }
        let width = bytes[0..<4].reversed().reduce(0) { $0 << 8 | Int($1) }
        let height = bytes[4..<8].reversed().reduce(0) { $0 << 8 | Int($1) }
        // vkQuake multiplies in 32 bits, so a corrupt header whose product wraps to the file's size gets past its
        // check; here a product that overflows is refused.
        let (pixels, overflow) = width.multipliedReportingOverflow(by: height)
        guard !overflow, bytes.count == 8 + pixels else { return nil }
        return DecodedImage(width: width, height: height, format: .indexed, pixels: Array(bytes[8...]))
    }
}
