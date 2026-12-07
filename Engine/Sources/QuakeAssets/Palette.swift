// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeFoundation

/// The 256-colour palette from `gfx/palette.lmp`. Every Quake image stores indices into it.
public struct Palette: Sendable, Equatable {
    public static let colorCount = 256
    public let colors: [256 of SIMD3<UInt8>]

    public init(data: Data, file: String = "gfx/palette.lmp") throws {
        var reader = BinaryReader(data, file: file, section: "RGB palette")
        try reader.require(data.count == Self.colorCount * 3, "expected 256 RGB triples")
        colors = try [256 of SIMD3<UInt8>] { _ in
            SIMD3(try reader.readByte(), try reader.readByte(), try reader.readByte())
        }
    }

    public subscript(index: UInt8) -> SIMD3<UInt8> { colors[Int(index)] }

    public func colors(for indices: some Sequence<UInt8>) -> [SIMD3<UInt8>] {
        indices.map { self[$0] }
    }

    public static func == (lhs: Palette, rhs: Palette) -> Bool { lhs.colors.elementsEqual(rhs.colors) }
}

/// The lighting table from `gfx/colormap.lmp`: 64 rows mapping a palette index to a darker or brighter one.
///
/// Row 0 is fully bright and row 63 is darkest. Rows beyond 64 in the file are ignored.
public struct Colormap: Sendable, Equatable {
    public static let lightLevelCount = 64
    public let table: [UInt8]

    public init(data: Data, file: String = "gfx/colormap.lmp") throws {
        let reader = BinaryReader(data, file: file, section: "colormap")
        let byteCount = Self.lightLevelCount * Palette.colorCount
        try reader.require(data.count >= byteCount, "expected 64 light levels")
        table = Array(data.prefix(byteCount))
    }

    /// The palette index a texel takes at a light level, or `nil` when the level is out of range.
    public func shade(_ texel: UInt8, lightLevel: Int) -> UInt8? {
        guard (0..<Self.lightLevelCount).contains(lightLevel) else { return nil }
        return table[lightLevel * Palette.colorCount + Int(texel)]
    }
}

/// A palette-indexed picture: an `.lmp` file or a picture lump inside a WAD.
public struct IndexedImage: Sendable, Equatable {
    public let width: Int
    public let height: Int
    /// Row-major palette indices. Index 255 is transparent in HUD pictures.
    public let pixels: [UInt8]

    public init(width: Int, height: Int, pixels: [UInt8]) {
        precondition(pixels.count == width * height, "pixel count must match the image size")
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    /// Reads the `.lmp` layout: 32-bit width, 32-bit height, then the pixels.
    public init(data: Data, file: String) throws {
        var reader = BinaryReader(data, file: file, section: "picture")
        let width = try reader.readInt(as: Int32.self)
        let height = try reader.readInt(as: Int32.self)
        let pixelCount = try reader.validatedPixelCount(width: width, height: height)
        self.init(width: width, height: height, pixels: try reader.readByteArray(pixelCount))
    }

    public subscript(x: Int, y: Int) -> UInt8 { pixels[y * width + x] }
}
