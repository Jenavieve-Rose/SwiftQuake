// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeFoundation

/// Decodes game data by path. Each call returns an independent value; nothing is cached here.
public struct GameAssets: Sendable {
    public let files: GameFileSystem
    public let palette: Palette
    public let colormap: Colormap

    public init(directory: URL) throws {
        try self.init(files: GameFileSystem(directory: directory))
    }

    public init(files: GameFileSystem) throws {
        self.files = files
        palette = try Palette(data: files.file("gfx/palette.lmp").contents)
        colormap = try Colormap(data: files.file("gfx/colormap.lmp").contents)
    }

    /// Loads `maps/<name>.bsp` under `profile`'s format rules and limits. The extended profile also reads the
    /// level's `.lit`, `.ent` and `.vis` sidecars (`GameFileSystem+Sidecars.swift`).
    public func map(named name: String, profile: EngineProfile = .classic) throws -> BSPMap {
        let file = try files.file("maps/\(name).bsp")
        return try BSPMap(
            data: file.contents, file: file.path, source: file.source, profile: profile,
            sidecars: profile == .extended ? files.sidecars(forMap: file, isLevel: true) : BSPSidecars())
    }

    public func aliasModel(at path: String) throws -> AliasModel {
        try AliasModel(data: files.file(path).contents, file: path)
    }

    public func spriteModel(at path: String) throws -> SpriteModel {
        try SpriteModel(data: files.file(path).contents, file: path)
    }

    public func sound(at path: String) throws -> SoundEffect {
        try SoundEffect(data: files.file(path).contents, file: path)
    }

    public func wad(at path: String = "gfx.wad") throws -> WADArchive {
        try WADArchive(data: files.file(path).contents, file: path)
    }

    public func picture(at path: String) throws -> IndexedImage {
        try IndexedImage(data: files.file(path).contents, file: path)
    }
}

/// Lets console scripts such as `default.cfg` be read from the game's pack files.
public struct PackedScripts: ScriptSource {
    public let files: GameFileSystem

    public init(files: GameFileSystem) {
        self.files = files
    }

    public func script(named name: String) -> String? {
        guard let contents = try? files.file(name).contents else { return nil }
        return String(decoding: contents.prefix { $0 != 0 }, as: UTF8.self)
    }
}
