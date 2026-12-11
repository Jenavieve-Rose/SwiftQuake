// SPDX-License-Identifier: GPL-2.0-or-later
// Search order follows id Software's WinQuake common.c (COM_AddGameDirectory, COM_FindFile).
import Foundation
import QuakeFoundation

/// A file found in the game's search path, and where it came from.
public struct GameFile: Sendable {
    public let path: String
    public let contents: Data
    /// The pack name, or the directory name for a loose file.
    public let source: String
}

/// The game's search path: `pak0.pak`, `pak1.pak`, … then loose files in the game directory.
///
/// Higher-numbered packs override lower ones, and any pack overrides a loose file. A mission pack or other
/// `-game` folder is searched before `id1`, as `COM_AddGameDirectory` puts each new directory at the head.
public struct GameFileSystem: Sendable {
    /// One directory of the search path and its packs.
    struct Layer: Sendable {
        let directory: URL
        /// Highest number first.
        let packs: [PackFile]
    }

    /// The game directory: the first on the search path, where WinQuake wrote saves and settings.
    public let directory: URL
    /// Packs in search order, highest number first, the game's before `id1`'s.
    public var packs: [PackFile] { layers.flatMap(\.packs) }
    private let layers: [Layer]

    public var packNames: [String] { packs.map(\.name) }

    public var packedPaths: [String] {
        Set(packs.flatMap(\.paths)).sorted()
    }

    /// Opens the game directory. Either the `id1` folder or the folder that contains it is accepted.
    public init(directory selected: URL) throws {
        let layer = try Self.layer(at: try Self.gameDirectory(for: selected))
        directory = layer.directory
        layers = [layer]
    }

    /// `-game`: the folder named `game` beside `id1`, searched first, then `id1`. `nil` or `id1` is the base game.
    public init(directory selected: URL, game: String?) throws {
        let base = try Self.layer(at: try Self.gameDirectory(for: selected))
        guard let game, game.lowercased() != "id1" else {
            self.directory = base.directory
            layers = [base]
            return
        }
        guard Self.isValidRelativePath(game), !game.contains("/"),
            let folder = Self.file(
                named: game.lowercased(), in: try Self.contents(of: base.directory.deletingLastPathComponent())),
            Self.isDirectory(folder)
        else {
            throw MalformedDataError(file: game, section: "game directory", offset: 0, reason: "no such game folder")
        }
        let layer = try Self.layer(at: folder.resolvingSymlinksInPath().standardizedFileURL)
        directory = layer.directory
        layers = [layer, base]
    }

    /// The game folders beside `id1` that hold a `pak0.pak`, such as `hipnotic` and `rogue`; `id1` first.
    public static func games(in selected: URL) -> [String] {
        guard let base = try? gameDirectory(for: selected),
            let siblings = try? contents(of: base.deletingLastPathComponent())
        else { return [] }
        let others = siblings.filter { folder in
            isDirectory(folder) && folder.standardizedFileURL != base.standardizedFileURL
                && (try? contents(of: folder)).flatMap { file(named: "pak0.pak", in: $0) } != nil
        }
        return ["id1"] + others.map { $0.lastPathComponent.lowercased() }
    }

    private static func layer(at directory: URL) throws -> Layer {
        let listing = try contents(of: directory)
        var packs: [PackFile] = []
        // Packs must be numbered consecutively from 0. A gap ends the search, as in WinQuake.
        while let url = file(named: "pak\(packs.count).pak", in: listing) {
            packs.append(try PackFile(contentsOf: url))
        }
        return Layer(directory: directory, packs: packs.reversed())
    }

    public func file(_ path: String) throws -> GameFile {
        guard Self.isValidRelativePath(path) else {
            throw MalformedDataError(file: path, section: "game directory", offset: 0, reason: "invalid relative path")
        }
        for layer in layers {
            for pack in layer.packs {
                if let contents = pack.contents(of: path) {
                    return GameFile(path: path, contents: contents, source: pack.name)
                }
            }
            if let url = Self.looseFile(path, in: layer.directory) {
                return GameFile(
                    path: path, contents: try Data(contentsOf: url), source: layer.directory.lastPathComponent)
            }
        }
        throw MalformedDataError(file: path, section: "game directory", offset: 0, reason: "file not found")
    }

    /// Where a loose file is on disk, searching the game's folder before `id1`: for files that are streamed
    /// rather than read whole, such as music.
    public func looseFileURL(_ path: String) -> URL? {
        guard Self.isValidRelativePath(path) else { return nil }
        return layers.lazy.compactMap { Self.looseFile(path, in: $0.directory) }.first
    }

    /// Every loose file found among `paths`, each folder in full before the next: the game's folder before `id1`,
    /// then `paths` in the order given. For a file that may come in several formats, such as a music track.
    public func looseFileURLs(anyOf paths: [String]) -> [URL] {
        let paths = paths.filter(Self.isValidRelativePath)
        return layers.flatMap { layer in paths.compactMap { Self.looseFile($0, in: layer.directory) } }
    }

    private static func looseFile(_ path: String, in directory: URL) -> URL? {
        let url = directory.appending(path: path).resolvingSymlinksInPath().standardizedFileURL
        guard url.pathComponents.starts(with: directory.pathComponents),
            FileManager.default.fileExists(atPath: url.path)
        else { return nil }
        return url
    }

    public func contains(_ path: String) -> Bool {
        (try? file(path)) != nil
    }

    // MARK: Directory discovery

    private static func gameDirectory(for selected: URL) throws -> URL {
        let selected = selected.resolvingSymlinksInPath().standardizedFileURL
        let listing = try contents(of: selected)
        if file(named: "pak0.pak", in: listing) == nil,
            let id1 = listing.first(where: { $0.lastPathComponent.lowercased() == "id1" && isDirectory($0) })
        {
            return id1.resolvingSymlinksInPath().standardizedFileURL
        }
        return selected
    }

    private static func contents(of directory: URL) throws -> [URL] {
        try FileManager.default
            .contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey])
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Exact case first, then case-insensitive, since the retail CD used upper-case names.
    private static func file(named name: String, in listing: [URL]) -> URL? {
        listing.first { $0.lastPathComponent == name }
            ?? listing.first { $0.lastPathComponent.lowercased() == name }
    }

    private static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    static func isValidRelativePath(_ path: String) -> Bool {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        return !components.contains { $0.isEmpty || $0 == "." || $0 == ".." }
            && !path.contains("\\")
            && !path.utf8.contains(0)
    }
}
