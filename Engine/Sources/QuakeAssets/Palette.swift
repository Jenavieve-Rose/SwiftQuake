// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeFoundation

/// The 256-colour palette from `gfx/palette.lmp`.
///
/// Every Quake image stores indices into it.
///
/// The file is 256 red, green, blue triples of one byte each. Pictures, textures and the framebuffer hold
/// palette indices, and the renderer looks the colour up here when it shows them.
///
/// ```swift
/// let palette = try Palette(data: try files.file("gfx/palette.lmp").contents)
/// let red = palette[251]
/// ```
public struct Palette: Sendable, Equatable {
    /// The number of colours in a palette.
    public static let colorCount = 256

    /// The colours, in index order: red, green and blue, 0 to 255.
    public let colors: [256 of SIMD3<UInt8>]

    /// Creates a palette from the bytes of a palette file.
    ///
    /// - Parameters:
    ///   - data: The file's contents: exactly 768 bytes.
    ///   - file: The file name to report in errors.
    /// - Throws: `MalformedDataError` when `data` isn't 768 bytes long.
    public init(data: Data, file: String = "gfx/palette.lmp") throws {
        var reader = BinaryReader(data, file: file, section: "RGB palette")
        try reader.require(data.count == Self.colorCount * 3, "expected 256 RGB triples")
        colors = try [256 of SIMD3<UInt8>] { _ in
            SIMD3(try reader.readByte(), try reader.readByte(), try reader.readByte())
        }
    }

    /// Returns `true` if the palettes hold the same colours; otherwise, `false`.
    public static func == (lhs: Palette, rhs: Palette) -> Bool { lhs.colors.elementsEqual(rhs.colors) }
}

/// The lighting table from `gfx/colormap.lmp`: 64 rows mapping a palette index to a darker or brighter one.
///
/// Row 0 is fully bright and row 63 is darkest. Rows beyond 64 in the file are ignored.
///
/// The table is 64 rows of 256 bytes, indexed by light level and then by palette index. Software rendering
/// shades a texel with one lookup in it.
///
/// ```swift
/// let colormap = try Colormap(data: try files.file("gfx/colormap.lmp").contents)
/// let dimmer = colormap.shade(100, lightLevel: 32)
/// ```
public struct Colormap: Sendable, Equatable {
    /// The number of light levels, which is the number of rows in the table.
    public static let lightLevelCount = 64

    /// The rows one after another, `lightLevelCount` × 256 bytes: the entry for light level `l` and palette
    /// index `i` is `table[l * 256 + i]`.
    public let table: [UInt8]

    /// Creates a colormap from the bytes of a colormap file.
    ///
    /// - Parameters:
    ///   - data: The file's contents: at least 64 × 256 bytes. Anything after that is ignored.
    ///   - file: The file name to report in errors.
    /// - Throws: `MalformedDataError` when `data` is shorter than 64 × 256 bytes.
    public init(data: Data, file: String = "gfx/colormap.lmp") throws {
        let reader = BinaryReader(data, file: file, section: "colormap")
        let byteCount = Self.lightLevelCount * Palette.colorCount
        try reader.require(data.count >= byteCount, "expected 64 light levels")
        table = Array(data.prefix(byteCount))
    }
}

/// A palette-indexed picture: an `.lmp` file or a picture lump inside a WAD.
///
/// The image holds one palette index for each pixel and no colours; ``Palette`` turns the indices into
/// colours. Menus, the status bar and sprite frames use this type.
///
/// ```swift
/// let image = try IndexedImage(data: try files.file("gfx/pause.lmp").contents, file: "gfx/pause.lmp")
/// let corner = image[0, 0]
/// ```
public struct IndexedImage: Sendable, Equatable {
    /// The image's width in pixels.
    public let width: Int

    /// The image's height in pixels.
    public let height: Int

    /// Row-major palette indices.
    ///
    /// Index 255 is transparent in HUD pictures.
    public let pixels: [UInt8]

    /// Creates an image from its size and pixels.
    ///
    /// - Parameters:
    ///   - width: The width in pixels.
    ///   - height: The height in pixels.
    ///   - pixels: Row-major palette indices, `width * height` of them.
    /// - Precondition: `pixels.count == width * height`.
    public init(width: Int, height: Int, pixels: [UInt8]) {
        precondition(pixels.count == width * height, "pixel count must match the image size")
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    /// Creates an image from the `.lmp` layout: 32-bit width, 32-bit height, then the pixels.
    ///
    /// - Parameters:
    ///   - data: The file's contents.
    ///   - file: The file name to report in errors.
    /// - Throws: `MalformedDataError` when the data is too short or the size isn't valid.
    public init(data: Data, file: String) throws {
        var reader = BinaryReader(data, file: file, section: "picture")
        let width = try reader.readInt(as: Int32.self)
        let height = try reader.readInt(as: Int32.self)
        let pixelCount = try reader.validatedPixelCount(width: width, height: height)
        self.init(width: width, height: height, pixels: try reader.readByteArray(pixelCount))
    }
}
