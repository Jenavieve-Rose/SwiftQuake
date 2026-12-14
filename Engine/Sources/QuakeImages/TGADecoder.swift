// SPDX-License-Identifier: GPL-2.0-or-later
// A port of stb_image 2.30's TGA loader (`stbi__tga_test`, `stbi__tga_load`), which vkQuake 1.37 decodes TGA files
// with, including its quirks: the colour-map start is skipped as bytes before the palette, an index past the
// palette reads entry 0, and bytes past the end of the file read as zero.
import Foundation

/// A decoder for TGA files that behaves like stb_image's, quirks included.
///
/// vkQuake decodes its external textures with stb_image, so replacement textures must come out the same here.
/// ``ImageDecoders`` calls ``accepts(_:)`` to sniff a file and ``decode(_:)`` to read it. Reads past the end of the
/// data return zero instead of failing, as stb's do.
///
/// ```swift
/// if TGADecoder.accepts(bytes), let image = TGADecoder.decode(bytes) { use(image) }
/// ```
enum TGADecoder {
    /// Returns `true` if the header describes a TGA that stb_image accepts, as `stbi__tga_test` does;
    /// otherwise, `false`.
    ///
    /// - Parameter bytes: The file's contents.
    /// - Returns: Whether the colour type, image type, size and bit depth are ones the loader handles.
    static func accepts(_ bytes: [UInt8]) -> Bool {
        var reader = LenientReader(bytes)
        reader.skip(1)
        let colorType = reader.byte()
        guard colorType <= 1 else { return false }
        let imageType = reader.byte()
        if colorType == 1 {
            guard imageType == 1 || imageType == 9 else { return false }
            reader.skip(4)
            guard [8, 15, 16, 24, 32].contains(reader.byte()) else { return false }
            reader.skip(4)
        } else {
            guard [2, 3, 10, 11].contains(imageType) else { return false }
            reader.skip(9)
        }
        guard reader.littleEndian16() >= 1, reader.littleEndian16() >= 1 else { return false }
        let bitsPerPixel = reader.byte()
        if colorType == 1, bitsPerPixel != 8, bitsPerPixel != 16 { return false }
        return [8, 15, 16, 24, 32].contains(bitsPerPixel)
    }

    /// Returns how many components a pixel decodes to and whether it is packed 5-5-5, as `stbi__tga_get_comp`
    /// does.
    ///
    /// - Parameters:
    ///   - bitsPerPixel: The pixel size in bits from the header (the palette entry size for an indexed image).
    ///   - isGrey: Whether the image type is greyscale, which makes a 16-bit pixel grey plus alpha.
    /// - Returns: The component count and the 5-5-5 flag, or `nil` for an unsupported depth.
    private static func components(bitsPerPixel: Int, isGrey: Bool) -> (count: Int, isRGB16: Bool)? {
        switch bitsPerPixel {
        case 8: (1, false)
        case 16 where isGrey: (2, false)
        case 15, 16: (3, true)
        case 24, 32: (bitsPerPixel / 8, false)
        default: nil
        }
    }

    /// Returns the image a TGA file holds, as `stbi__tga_load` followed by stb's conversion to four components.
    ///
    /// Handles uncompressed and run-length-encoded, indexed, colour and grey images, either way up. A size that
    /// the file couldn't possibly fill is refused before anything is allocated.
    ///
    /// ```swift
    /// let image = TGADecoder.decode(bytes)  // `.format == .rgba`, bytes in R, G, B, A order
    /// ```
    ///
    /// - Parameter bytes: The file's contents.
    /// - Returns: The image in RGBA, or `nil` when the header is unsupported or its size is invalid.
    static func decode(_ bytes: [UInt8]) -> DecodedImage? {
        var reader = LenientReader(bytes)
        let idLength = reader.byte()
        let isIndexed = reader.byte() != 0
        var imageType = reader.byte()
        let paletteStart = reader.littleEndian16()
        let paletteLength = reader.littleEndian16()
        let paletteBits = reader.byte()
        reader.skip(4)  // x and y origin, unused by stb
        let width = reader.littleEndian16()
        let height = reader.littleEndian16()
        let bitsPerPixel = reader.byte()
        let isBottomUp = (reader.byte() >> 5) & 1 == 0
        let isRLE = imageType >= 8
        if isRLE { imageType -= 8 }
        guard
            let (components, isRGB16) = isIndexed
                ? Self.components(bitsPerPixel: paletteBits, isGrey: false)
                : Self.components(bitsPerPixel: bitsPerPixel, isGrey: imageType == 3),
            width > 0, height > 0,
            // `stbi__mad3sizes_valid`, for the decoded buffer and the four-component copy stb converts it to: each
            // size must fit in an `int`.
            width * height * 4 <= Int(Int32.max),
            // A packet gives at most 128 pixels for two or more bytes, so a whole file holds at most 128 pixels a
            // byte. stb would read a larger claim from zeros past the end; it is refused before allocating.
            width * height <= 128 * bytes.count
        else { return nil }
        reader.skip(idLength)

        var data = [UInt8](repeating: 0, count: width * height * components)
        if !isIndexed && !isRLE && !isRGB16 {
            for row in 0..<height {
                let target = (isBottomUp ? height - row - 1 : row) * width * components
                for index in 0..<width * components { data[target + index] = UInt8(reader.byte()) }
            }
        } else {
            var palette: [UInt8] = []
            if isIndexed {
                guard paletteLength > 0 else { return nil }
                reader.skip(paletteStart)
                for _ in 0..<paletteLength {
                    if isRGB16 {
                        palette += rgb16(&reader)
                    } else {
                        guard reader.position + components <= bytes.count else { return nil }
                        for _ in 0..<components { palette.append(UInt8(reader.byte())) }
                    }
                }
            }
            var pixel = [UInt8](repeating: 0, count: 4)
            var runLength = 0
            var isRepeating = false
            for index in 0..<width * height {
                var readsPixel = true
                if isRLE {
                    if runLength == 0 {
                        let command = reader.byte()
                        runLength = 1 + (command & 127)
                        isRepeating = command >> 7 != 0
                    } else if isRepeating {
                        readsPixel = false
                    }
                }
                if readsPixel {
                    if isIndexed {
                        var entry = bitsPerPixel == 8 ? reader.byte() : reader.littleEndian16()
                        if entry >= paletteLength { entry = 0 }
                        for component in 0..<components { pixel[component] = palette[entry * components + component] }
                    } else if isRGB16 {
                        let rgb = rgb16(&reader)
                        pixel[0] = rgb[0]
                        pixel[1] = rgb[1]
                        pixel[2] = rgb[2]
                    } else {
                        for component in 0..<components { pixel[component] = UInt8(reader.byte()) }
                    }
                }
                for component in 0..<components { data[index * components + component] = pixel[component] }
                runLength -= 1
            }
            if isBottomUp {
                let rowBytes = width * components
                for row in 0..<height / 2 {
                    let top = row * rowBytes
                    let bottom = (height - 1 - row) * rowBytes
                    for offset in 0..<rowBytes { data.swapAt(top + offset, bottom + offset) }
                }
            }
        }
        if components >= 3 && !isRGB16 {
            for index in stride(from: 0, to: data.count, by: components) { data.swapAt(index, index + 2) }
        }
        return DecodedImage(
            width: width, height: height, format: .rgba, pixels: expandToRGBA(data, components: components))
    }

    /// Reads a packed 5-5-5 pixel, as `stbi__tga_read_rgb16` does, scaling each channel to 0...255 by integer
    /// division.
    ///
    /// - Parameter reader: The reader, advanced by two bytes.
    /// - Returns: The red, green and blue values.
    private static func rgb16(_ reader: inout LenientReader) -> [UInt8] {
        let value = reader.littleEndian16()
        return [10, 5, 0].map { shift in UInt8(((value >> shift) & 31) * 255 / 31) }
    }

    /// Returns `data` converted to four components, as `stbi__convert_format` does.
    ///
    /// Grey is copied to red, green and blue; missing alpha is 255.
    ///
    /// - Parameters:
    ///   - data: The pixels, `components` bytes each, in R, G, B (, A) or grey (, A) order.
    ///   - components: The number of bytes per pixel in `data`, from 1 to 4.
    /// - Returns: The pixels as red, green, blue and alpha.
    static func expandToRGBA(_ data: [UInt8], components: Int) -> [UInt8] {
        guard components != 4 else { return data }
        var rgba: [UInt8] = []
        rgba.reserveCapacity(data.count / components * 4)
        for index in stride(from: 0, to: data.count, by: components) {
            switch components {
            case 1: rgba += [data[index], data[index], data[index], 255]
            case 2: rgba += [data[index], data[index], data[index], data[index + 1]]
            default: rgba += [data[index], data[index + 1], data[index + 2], 255]
            }
        }
        return rgba
    }
}
