// SPDX-License-Identifier: GPL-2.0-or-later
// Search order follows id Software's WinQuake common.c (COM_AddGameDirectory, COM_FindFile).
import Foundation
import QuakeFoundation

/// A file found in the game's search path, and where it came from.
///
/// ``GameFileSystem/file(_:)`` returns one of these. It holds the whole file in memory.
///
/// ```swift
/// let file = try files.file("gfx/palette.lmp")
/// print(file.source, file.contents.count)
/// ```
public struct GameFile: Sendable {
    /// The path that was asked for, relative to the game directory, such as `maps/start.bsp`.
    public let path: String

    /// The file's bytes.
    public let contents: Data

    /// The pack name, or the directory name for a loose file.
    public let source: String
}

/// The game's search path: `pak0.pak`, `pak1.pak`, … then loose files in the game directory.
///
/// Higher-numbered packs override lower ones, and any pack overrides a loose file. A mission pack or other
/// `-game` folder is searched before `id1`, as `COM_AddGameDirectory` puts each new directory at the head.
///
/// The search path is made of layers: the base game's directory (`id1`) and, when a `-game` folder is chosen,
/// that folder in front of it. Each layer holds its numbered packs and then its loose files. Paths are
/// relative to the game directory, use `/`, and may not contain `.` or `..` components, so a lookup can't
/// leave the game's folders.
///
/// ```swift
/// let files = try GameFileSystem(directory: quakeFolder, game: "hipnotic")
/// let bsp = try files.file("maps/start.bsp")
/// if files.contains("gfx/pop.lmp") { print(bsp.source) }
/// ```
public struct GameFileSystem: Sendable {
    /// One directory of the search path and its packs.
    ///
    /// A layer is made when the file system opens: the directory is listed once and its `pak0.pak`,
    /// `pak1.pak`, … are read.
    struct Layer: Sendable {
        /// The folder the layer's loose files are looked up in.
        let directory: URL

        /// The layer's packs in search order, highest number first.
        let packs: [PackFile]
    }

    /// The game directory: the first on the search path, where WinQuake wrote saves and settings.
    public let directory: URL

    /// Packs in search order, highest number first, the game's before `id1`'s.
    ///
    /// - Complexity: O(*n*), where *n* is the number of packs.
    public var packs: [PackFile] { layers.flatMap(\.packs) }

    /// The search path's layers, the game's folder first.
    private let layers: [Layer]

    /// The file names of the packs, in search order.
    public var packNames: [String] { packs.map(\.name) }

    /// Every path held by any pack, without duplicates, sorted.
    ///
    /// - Complexity: O(*n* log *n*), where *n* is the total number of pack entries.
    public var packedPaths: [String] {
        Set(packs.flatMap(\.paths)).sorted()
    }

    /// Opens the game directory.
    ///
    /// Either the `id1` folder or the folder that contains it is accepted.
    ///
    /// ```swift
    /// let files = try GameFileSystem(directory: URL(filePath: "/Games/Quake"))
    /// ```
    ///
    /// - Parameter selected: The `id1` folder, or the folder that contains `id1`.
    /// - Throws: An error from the file system when the folder can't be listed, or `MalformedDataError`
    ///   when a pack in it is malformed.
    public init(directory selected: URL) throws {
        let layer = try Self.layer(at: try Self.gameDirectory(for: selected))
        directory = layer.directory
        layers = [layer]
    }

    /// Opens the game directory with a `-game` folder searched before it.
    ///
    /// The folder named `game` (found beside `id1`, ignoring case) is searched first, then `id1`. `nil` or
    /// `"id1"` means the base game alone. ``directory`` is the `-game` folder when there is one.
    ///
    /// ```swift
    /// let files = try GameFileSystem(directory: quakeFolder, game: "rogue")
    /// ```
    ///
    /// - Parameters:
    ///   - selected: The `id1` folder, or the folder that contains `id1`.
    ///   - game: The name of a game folder beside `id1`, or `nil` for the base game.
    /// - Throws: `MalformedDataError` when `game` isn't a plain folder name or no such folder exists, or when
    ///   a pack is malformed; an error from the file system when a folder can't be listed.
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

    /// Returns the game folders beside `id1` that hold a `pak0.pak`, such as `hipnotic` and `rogue`; `id1` first.
    ///
    /// ```swift
    /// let names = GameFileSystem.games(in: quakeFolder)   // ["id1", "rogue"]
    /// ```
    ///
    /// - Parameter selected: The `id1` folder, or the folder that contains `id1`.
    /// - Returns: The folder names in lower case, `id1` first and the others in name order. An empty array when the
    ///   folder can't be read.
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

    /// Reads a directory's numbered packs into a layer.
    ///
    /// - Parameter directory: The folder to list.
    /// - Returns: The layer, with its packs highest number first.
    /// - Throws: An error from the file system when the folder can't be listed, or `MalformedDataError` when
    ///   a pack is malformed.
    private static func layer(at directory: URL) throws -> Layer {
        let listing = try contents(of: directory)
        var packs: [PackFile] = []
        // Packs must be numbered consecutively from 0. A gap ends the search, as in WinQuake.
        while let url = file(named: "pak\(packs.count).pak", in: listing) {
            packs.append(try PackFile(contentsOf: url))
        }
        return Layer(directory: directory, packs: packs.reversed())
    }

    /// Returns the first file on the search path with the given path.
    ///
    /// Each layer is searched in turn, its packs (highest number first) before its loose files.
    ///
    /// ```swift
    /// let palette = try files.file("gfx/palette.lmp").contents
    /// ```
    ///
    /// - Parameter path: A path relative to the game directory, such as `maps/start.bsp`. It uses `/`.
    /// - Returns: The file's bytes, with the pack or folder name it came from.
    /// - Throws: `MalformedDataError` when `path` is invalid (empty, `.` or `..` components, a backslash or a
    ///   zero byte) or no layer has the file; an error from the file system when a loose file can't be read.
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

    /// Returns where a loose file is on disk, searching the game's folder before `id1`; for files that are
    /// streamed rather than read whole, such as music.
    ///
    /// Packs aren't searched, and a path that leaves the layer's folder through a symbolic link finds nothing.
    ///
    /// - Parameter path: A path relative to the game directory.
    /// - Returns: The file's URL, or `nil` if the path is invalid or no layer has a loose file there.
    public func looseFileURL(_ path: String) -> URL? {
        guard Self.isValidRelativePath(path) else { return nil }
        return layers.lazy.compactMap { Self.looseFile(path, in: $0.directory) }.first
    }

    /// Returns every loose file found among `paths`, each folder in full before the next: the game's folder
    /// before `id1`, then `paths` in the order given.
    ///
    /// For a file that may come in several formats, such as a music track.
    ///
    /// - Parameter paths: Candidate paths relative to the game directory. Invalid ones are skipped.
    /// - Returns: The URLs of the files that exist, in search order.
    public func looseFileURLs(anyOf paths: [String]) -> [URL] {
        let paths = paths.filter(Self.isValidRelativePath)
        return layers.flatMap { layer in paths.compactMap { Self.looseFile($0, in: layer.directory) } }
    }

    /// Returns a loose file inside a directory, or `nil` if there isn't one.
    ///
    /// A file whose resolved location is outside `directory` (through a symbolic link) counts as missing.
    ///
    /// - Parameters:
    ///   - path: A path relative to `directory`.
    ///   - directory: The folder to look in.
    /// - Returns: The file's standardised URL, or `nil`.
    private static func looseFile(_ path: String, in directory: URL) -> URL? {
        let url = directory.appending(path: path).resolvingSymlinksInPath().standardizedFileURL
        guard url.pathComponents.starts(with: directory.pathComponents),
            FileManager.default.fileExists(atPath: url.path)
        else { return nil }
        return url
    }

    // MARK: Directory discovery

    /// Returns the folder that holds the game's packs, given the folder the player chose.
    ///
    /// The chosen folder is used if it has a `pak0.pak`; otherwise its `id1` subfolder is used if it has one.
    ///
    /// - Parameter selected: The folder the player chose.
    /// - Returns: The resolved `id1` folder, or `selected` when no `id1` is inside it.
    /// - Throws: An error from the file system when `selected` can't be listed.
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

    /// Returns the entries of a directory in name order.
    ///
    /// - Parameter directory: The folder to list.
    /// - Returns: The URLs of its entries, sorted by file name.
    /// - Throws: An error from the file system when the folder can't be listed.
    private static func contents(of directory: URL) throws -> [URL] {
        try FileManager.default
            .contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey])
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Returns the entry of a listing with a given name.
    ///
    /// Exact case first, then case-insensitive, since the retail CD used upper-case names.
    ///
    /// - Parameters:
    ///   - name: The name to find. The case-insensitive match needs it in lower case.
    ///   - listing: The directory's entries.
    /// - Returns: The matching entry, or `nil`.
    private static func file(named name: String, in listing: [URL]) -> URL? {
        listing.first { $0.lastPathComponent == name }
            ?? listing.first { $0.lastPathComponent.lowercased() == name }
    }

    /// Returns `true` if `url` is a folder; otherwise, `false`.
    ///
    /// - Parameter url: The item to test.
    /// - Returns: Whether the item is a directory. Unreadable items count as no.
    private static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    /// Returns `true` if `path` is safe to look up under the game directory; otherwise, `false`.
    ///
    /// A valid path has no empty, `.` or `..` components (so it isn't absolute and can't climb out), no
    /// backslash and no zero byte.
    ///
    /// - Parameter path: The path to test.
    /// - Returns: Whether the path is valid.
    static func isValidRelativePath(_ path: String) -> Bool {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        return !components.contains { $0.isEmpty || $0 == "." || $0 == ".." }
            && !path.contains("\\")
            && !path.utf8.contains(0)
    }
}
