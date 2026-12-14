// SPDX-License-Identifier: GPL-2.0-or-later
// Picture loading follows id Software's WinQuake draw.c (Draw_Init, Draw_PicFromWad, Draw_CachePic and the
// version number Draw_ConsoleBackground stamps into the console background) and wad.c.
import QuakeAssets
import QuakeFoundation

/// The 2D layer's images: every picture in `gfx.wad`, the 128 by 128 character sheet, and `.lmp` files.
///
/// The library is made once when a renderer starts. It reads every picture lump of `gfx.wad` and the
/// character sheet, and preloads the `.lmp` pictures the screen draws every frame (``screenPictures``), so
/// drawing them never touches the disk. Other `.lmp` pictures, such as the menu's, load the first time
/// ``picture(at:)`` is asked for them and are kept. The console background has the version number stamped
/// into it as it loads, as WinQuake's `Draw_ConsoleBackground` does.
///
/// ```swift
/// var pictures = try PictureLibrary(assets: assets)
/// let pause = pictures.picture(at: "gfx/pause.lmp")
/// let ammo = pictures.wadPicture("sb_shells")
/// ```
public struct PictureLibrary: Sendable {
    /// The character sheet's size: 16 by 16 glyphs of 8 by 8 pixels.
    static let characterSheetSize = 128

    /// The number Draw_ConsoleBackground writes at the bottom right of the console (`VERSION`).
    static let versionText = "1.09"

    /// `conchars`: 256 glyphs; index 0 is transparent.
    public let characters: [UInt8]

    /// Every picture lump of `gfx.wad`, keyed by lump name.
    let wadPictures: [String: IndexedImage]

    /// The `.lmp` pictures loaded so far, keyed by their path in the game files.
    private var files: [String: IndexedImage] = [:]

    /// The game files that `.lmp` pictures load from.
    private let assets: GameAssets

    /// Creates a library holding the pictures of `gfx.wad`, the character sheet and the preloaded `.lmp` files.
    ///
    /// A preloaded picture that can't be read is left out rather than failing the library; asking for it
    /// later returns `nil`.
    ///
    /// - Parameter assets: The game files to read `gfx.wad` and the `.lmp` pictures from.
    /// - Throws: Whatever reading `gfx.wad` throws, and `MalformedDataError` when the wad has no `conchars`
    ///   lump of at least 128 by 128 bytes.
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

    /// The path of the console's background picture.
    static let consoleBackground = "gfx/conback.lmp"

    /// The `.lmp` pictures the screen and status bar draw, loaded up front so drawing never touches the disk.
    static let screenPictures = [
        consoleBackground, "gfx/pause.lmp", "gfx/loading.lmp", "gfx/complete.lmp", "gfx/inter.lmp", "gfx/finale.lmp",
        "gfx/ranking.lmp",
    ]

    /// Returns a picture from `gfx.wad` by name, as WinQuake's `Draw_PicFromWad` does.
    ///
    /// ```swift
    /// let shells = pictures.wadPicture("sb_shells")
    /// ```
    ///
    /// - Parameter name: The lump's name; the case is ignored.
    /// - Returns: The picture, or `nil` when the wad has no picture lump of that name.
    public func wadPicture(_ name: String) -> IndexedImage? { wadPictures[name.lowercased()] }

    /// Returns a `.lmp` picture from the game files, loading it the first time, as WinQuake's `Draw_CachePic` does.
    ///
    /// ```swift
    /// if let picture = pictures.picture(at: "gfx/pause.lmp") { framebuffer.drawPicture(picture, x: x, y: y) }
    /// ```
    ///
    /// - Parameter path: The picture's path in the game files, such as `gfx/pause.lmp`.
    /// - Returns: The picture, or `nil` when the file is missing or can't be read.
    public mutating func picture(at path: String) -> IndexedImage? {
        if let cached = files[path] { return cached }
        guard let loaded = try? assets.picture(at: path) else { return nil }
        files[path] = loaded
        return loaded
    }

    /// Returns a `.lmp` picture only if it is already loaded, without loading it.
    ///
    /// Use this where the library can't be mutated. Every path in ``screenPictures`` is loaded when the
    /// library is made, as is any path ``picture(at:)`` has loaded since.
    ///
    /// - Parameter path: The picture's path in the game files, such as `gfx/conback.lmp`.
    /// - Returns: The picture, or `nil` when it hasn't been loaded.
    public func loadedPicture(at path: String) -> IndexedImage? { files[path] }

    /// Returns the console background with the version number drawn on it, as `Draw_CharToConback` does.
    ///
    /// The version text is drawn in glyphs offset by 0x60, 43 pixels from the right edge on row 186.
    ///
    /// - Parameter background: The console background as loaded from `gfx/conback.lmp`.
    /// - Returns: A copy of `background` with ``versionText`` stamped into it.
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
