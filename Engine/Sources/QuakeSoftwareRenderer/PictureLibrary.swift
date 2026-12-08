// SPDX-License-Identifier: GPL-2.0-or-later
// Picture loading follows id Software's WinQuake draw.c (Draw_Init, Draw_PicFromWad, Draw_CachePic and the
// version number Draw_ConsoleBackground stamps into the console background) and wad.c.
import QuakeAssets
import QuakeFoundation

/// The 2D layer's images: every picture in `gfx.wad`, the 128 by 128 character sheet, and `.lmp` files.
public struct PictureLibrary: Sendable {
    /// The character sheet's size: 16 by 16 glyphs of 8 by 8 pixels.
    static let characterSheetSize = 128
    /// The number Draw_ConsoleBackground writes at the bottom right of the console (`VERSION`).
    static let versionText = "1.09"

    /// `conchars`: 256 glyphs; index 0 is transparent.
    public let characters: [UInt8]
    let wadPictures: [String: IndexedImage]
    private var files: [String: IndexedImage] = [:]
    private let assets: GameAssets

    public init(assets: GameAssets) throws {
        let wad = try assets.wad()
        var pictures: [String: IndexedImage] = [:]
        for lump in wad.lumps where lump.kind == .picture {
            pictures[lump.name] = try wad.picture(named: lump.name)
        }
        wadPictures = pictures
        let sheetSize = Self.characterSheetSize * Self.characterSheetSize
        guard let sheet = wad.lump(named: "conchars"), sheet.contents.count >= sheetSize else {
            throw MalformedDataError(file: wad.file, section: "conchars", offset: 0, reason: "missing character sheet")
        }
        characters = Array(sheet.contents.prefix(sheetSize))
        self.assets = assets
        for path in Self.screenPictures { files[path] = try? assets.picture(at: path) }
        if let background = files[Self.consoleBackground] {
            files[Self.consoleBackground] = stampVersion(on: background)
        }
    }

    /// The `.lmp` pictures the screen and status bar draw, loaded up front so drawing never touches the disk.
    static let consoleBackground = "gfx/conback.lmp"
    static let screenPictures = [
        consoleBackground, "gfx/pause.lmp", "gfx/loading.lmp", "gfx/complete.lmp", "gfx/inter.lmp", "gfx/finale.lmp",
        "gfx/ranking.lmp",
    ]

    /// Draw_PicFromWad: a picture from `gfx.wad`, by case-insensitive name.
    public func wadPicture(_ name: String) -> IndexedImage? { wadPictures[name.lowercased()] }

    /// Draw_CachePic: a `.lmp` picture from the game files, loaded once.
    public mutating func picture(at path: String) -> IndexedImage? {
        if let cached = files[path] { return cached }
        guard let loaded = try? assets.picture(at: path) else { return nil }
        files[path] = loaded
        return loaded
    }

    /// A preloaded `.lmp` picture.
    public func loadedPicture(at path: String) -> IndexedImage? { files[path] }

    // Draw_CharToConback: the version in glyphs offset by 0x60, 43 pixels from the right on row 186.
    private func stampVersion(on background: IndexedImage) -> IndexedImage {
        var pixels = background.pixels
        let origin = background.width * 186 + background.width - 43
        for (position, scalar) in Self.versionText.unicodeScalars.enumerated() {
            let glyph = Int(scalar.value & 0xFF)
            let source = (glyph >> 4) * 1024 + (glyph & 15) * 8
            for row in 0..<8 {
                for column in 0..<8 {
                    let texel = characters[source + row * Self.characterSheetSize + column]
                    let target = origin + position * 8 + row * background.width + column
                    if texel != 0 && pixels.indices.contains(target) { pixels[target] = 0x60 &+ texel }
                }
            }
        }
        return IndexedImage(width: background.width, height: background.height, pixels: pixels)
    }
}
