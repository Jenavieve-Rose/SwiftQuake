// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeFoundation

/// A decoder for the game's data files, looked up by path through a ``GameFileSystem``.
///
/// Each call reads the file and returns an independent decoded value; nothing is cached here, so a caller
/// that needs a model or picture again keeps the value it got. The palette and colormap are decoded once, when
/// the value is created, because every picture and light level depends on them.
///
/// ```swift
/// let assets = try GameAssets(directory: quakeFolder)
/// let start = try assets.map(named: "start")
/// let grunt = try assets.aliasModel(at: "progs/soldier.mdl")
/// let color = assets.palette[assets.colormap.shade(10, lightLevel: 20) ?? 10]
/// ```
public struct GameAssets: Sendable {
    /// The search path every lookup goes through.
    public let files: GameFileSystem

    /// The game's 256 colours, from `gfx/palette.lmp`.
    public let palette: Palette

    /// The game's light table, from `gfx/colormap.lmp`.
    public let colormap: Colormap

    /// Creates an assets decoder for the game in a folder.
    ///
    /// - Parameter directory: The `id1` folder, or the folder that contains it.
    /// - Throws: `MalformedDataError` when the folder has no readable `gfx/palette.lmp` or `gfx/colormap.lmp`,
    ///   or when either file is the wrong size.
    public init(directory: URL) throws {
        try self.init(files: GameFileSystem(directory: directory))
    }

    /// Creates an assets decoder that reads through an existing search path.
    ///
    /// - Parameter files: The search path to read from, for example one that includes a `-game` folder.
    /// - Throws: `MalformedDataError` when the search path has no readable `gfx/palette.lmp` or
    ///   `gfx/colormap.lmp`, or when either file is the wrong size.
    public init(files: GameFileSystem) throws {
        self.files = files
        palette = try Palette(data: files.file("gfx/palette.lmp").contents)
        colormap = try Colormap(data: files.file("gfx/colormap.lmp").contents)
    }

    /// Loads `maps/<name>.bsp` under `profile`'s format rules and limits.
    ///
    /// The classic profile accepts only version 29 maps within WinQuake's limits. The extended profile accepts
    /// every ``BSPFormat`` under vkQuake's load rules, and also reads the files beside the level: its `.lit`,
    /// `.ent` and `.vis` sidecars and the texture WADs its worldspawn names (see
    /// ``GameFileSystem/sidecars(forMap:isLevel:readsWads:)``).
    ///
    /// ```swift
    /// let map = try assets.map(named: "e1m1")
    /// let large = try assets.map(named: level, profile: .extended)
    /// ```
    ///
    /// - Parameters:
    ///   - name: The map's name without folder or extension, such as `"start"`.
    ///   - profile: The rules to decode and check the map under. The default is classic.
    /// - Returns: The decoded map, which remembers the pack or folder it came from.
    /// - Throws: `MalformedDataError` when the file is missing, is in a format `profile` doesn't accept, or
    ///   isn't a valid BSP.
    public func map(named name: String, profile: EngineProfile = .classic) throws -> BSPMap {
        let file = try files.file("maps/\(name).bsp")
        return try BSPMap(
            data: file.contents, file: file.path, source: file.source, profile: profile,
            sidecars: profile == .extended ? files.sidecars(forMap: file, isLevel: true) : BSPSidecars())
    }

    /// Loads an alias (`.mdl`) model.
    ///
    /// ```swift
    /// let player = try assets.aliasModel(at: "progs/player.mdl")
    /// ```
    ///
    /// - Parameter path: The model's path in the search path, such as `"progs/player.mdl"`.
    /// - Returns: The decoded model.
    /// - Throws: `MalformedDataError` when the file is missing or isn't a valid alias model.
    public func aliasModel(at path: String) throws -> AliasModel {
        try AliasModel(data: files.file(path).contents, file: path)
    }

    /// Loads a sprite (`.spr`) model.
    ///
    /// ```swift
    /// let flame = try assets.spriteModel(at: "progs/flame2.spr")
    /// ```
    ///
    /// - Parameter path: The sprite's path in the search path, such as `"progs/flame2.spr"`.
    /// - Returns: The decoded sprite.
    /// - Throws: `MalformedDataError` when the file is missing or isn't a valid sprite.
    public func spriteModel(at path: String) throws -> SpriteModel {
        try SpriteModel(data: files.file(path).contents, file: path)
    }

    /// Loads a sound effect from a `.wav` file.
    ///
    /// ```swift
    /// let shot = try assets.sound(at: "sound/weapons/guncock.wav")
    /// ```
    ///
    /// - Parameter path: The sound's path in the search path, including the `sound/` folder.
    /// - Returns: The decoded sound, widened to 16-bit samples.
    /// - Throws: `MalformedDataError` when the file is missing or isn't a mono 8-bit or 16-bit PCM WAVE file.
    public func sound(at path: String) throws -> SoundEffect {
        try SoundEffect(data: files.file(path).contents, file: path)
    }

    /// Loads a WAD archive.
    ///
    /// ```swift
    /// let hud = try assets.wad()
    /// ```
    ///
    /// - Parameter path: The archive's path in the search path. The default is the HUD picture archive,
    ///   `gfx.wad`.
    /// - Returns: The decoded archive.
    /// - Throws: `MalformedDataError` when the file is missing or isn't a valid WAD.
    public func wad(at path: String = "gfx.wad") throws -> WADArchive {
        try WADArchive(data: files.file(path).contents, file: path)
    }

    /// Loads a palette-indexed picture from an `.lmp` file.
    ///
    /// ```swift
    /// let pause = try assets.picture(at: "gfx/pause.lmp")
    /// ```
    ///
    /// - Parameter path: The picture's path in the search path.
    /// - Returns: The decoded picture.
    /// - Throws: `MalformedDataError` when the file is missing or its size doesn't match its pixels.
    public func picture(at path: String) throws -> IndexedImage {
        try IndexedImage(data: files.file(path).contents, file: path)
    }
}

/// A source of console scripts that reads them from the game's search path.
///
/// The console runs `default.cfg` and similar files through a ``ScriptSource``. This one finds them in the
/// pack files (or loose files) of a ``GameFileSystem``, so scripts that ship inside `pak0.pak` work.
///
/// ```swift
/// let scripts = PackedScripts(files: assets.files)
/// let text = scripts.script(named: "default.cfg")
/// ```
public struct PackedScripts: ScriptSource {
    /// The search path scripts are read from.
    public let files: GameFileSystem

    /// Creates a script source over a search path.
    ///
    /// - Parameter files: The search path to read scripts from.
    public init(files: GameFileSystem) {
        self.files = files
    }

    /// Returns the text of a script, or `nil` if the search path has no such file.
    ///
    /// The text stops at the first zero byte, as a C string would.
    ///
    /// - Parameter name: The script's path in the search path, such as `"default.cfg"`.
    /// - Returns: The script as UTF-8 text, or `nil` when the file is missing.
    public func script(named name: String) -> String? {
        guard let contents = try? files.file(name).contents else { return nil }
        return String(decoding: contents.prefix { $0 != 0 }, as: UTF8.self)
    }
}
