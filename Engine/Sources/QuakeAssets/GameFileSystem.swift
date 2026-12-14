// SPDX-License-Identifier: GPL-2.0-or-later
// Search order follows id Software's WinQuake common.c (COM_AddGameDirectory, COM_FindFile).
import Foundation
import QuakeFoundation

/// A file found in the game's search path, and where it came from.
///
/// ``GameFileSystem/file(_:)`` returns one of these. It holds the whole file in memory. ``source`` names the
/// pack or folder the bytes came from, ``folder`` the game folder that pack belongs to, and ``priority`` that
/// folder's place on the search path, so that two files can be compared by which would be found first.
///
/// ```swift
/// let file = try files.file("gfx/palette.lmp")
/// print(file.folder, file.source, file.contents.count)  // id1 pak0.pak 768
/// ```
public struct GameFile: Sendable {
    /// The path that was asked for, relative to the game directory, such as `maps/start.bsp`.
    public let path: String

    /// The file's bytes.
    public let contents: Data

    /// The pack name, or the directory name for a loose file.
    public let source: String

    /// The name of the game folder the file was found in, such as `id1`.
    ///
    /// For a file from a pack this is the folder that holds the pack; for a loose file it equals ``source``.
    public let folder: String

    /// The folder's place on the search path: 0 for `id1`, and one more for each folder stacked on it.
    ///
    /// The order is that of vkQuake's `path_id` (`common.c`). A pack and the loose files of one folder share
    /// it. Sidecars use it to refuse a file from a folder beneath the map's.
    public let priority: Int
}

/// The game's search path: `pak0.pak`, `pak1.pak`, … then loose files in the game directory.
///
/// Higher-numbered packs override lower ones, and any pack overrides a loose file. A mission pack or other
/// `-game` folder is searched before `id1`, as `COM_AddGameDirectory` puts each new directory at the head.
///
/// The search path is made of layers: the base game's directory (`id1`) and, in front of it, each folder the
/// player stacked on it, the last searched first. Each layer holds its numbered packs and then its loose
/// files. ``gameNames`` lists the stacked folders and ``GameFile/priority`` says which layer a file came from.
///
/// Paths are relative to the game directory, use `/`, and may not contain `.` or `..` components, so a path
/// can't climb out of the game's folders. A loose file or a game folder may still be a symbolic link to
/// somewhere else, as in WinQuake and vkQuake.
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

    /// Packs in search order, highest number first, each stacked folder's before those beneath it and `id1`'s last.
    ///
    /// - Complexity: O(*n*), where *n* is the number of packs.
    public var packs: [PackFile] { layers.flatMap(\.packs) }

    /// The search path's layers in search order: the last stacked folder first and `id1` last.
    private let layers: [Layer]

    /// The file names of the packs, in search order.
    public var packNames: [String] { packs.map(\.name) }

    /// Every path held by any pack, without duplicates, sorted.
    ///
    /// - Complexity: O(*n* log *n*), where *n* is the total number of pack entries.
    public var packedPaths: [String] {
        Set(packs.flatMap(\.paths)).sorted()
    }

    /// Opens the base game's directory.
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
        gameNames = []
    }

    /// Opens the game directory with the folders a `-game` value names searched before it.
    ///
    /// The folder named `game` (found beside `id1`, ignoring case) is searched first, then `id1`. `nil` or
    /// `"id1"` means the base game alone. Several folders may be stacked with `;` (`quoth;mymod`), the last
    /// searched first, as in vkQuake's `game` command. ``directory`` is the folder searched first.
    ///
    /// ```swift
    /// let files = try GameFileSystem(directory: quakeFolder, game: "rogue")
    /// let stacked = try GameFileSystem(directory: quakeFolder, game: "quoth;mymod")
    /// ```
    ///
    /// - Parameters:
    ///   - selected: The `id1` folder, or the folder that contains `id1`.
    ///   - game: The names of game folders beside `id1`, separated by `;` and oldest first, or `nil` for the
    ///     base game.
    /// - Throws: `MalformedDataError` when a name isn't a plain folder name or no such folder exists, or when
    ///   a pack is malformed; an error from the file system when a folder can't be listed. The folder that
    ///   contains `id1` is listed even for the base game.
    public init(directory selected: URL, game: String?) throws {
        try self.init(directory: selected, games: Self.gameNames(from: game ?? ""))
    }

    /// Opens the base game with the folders in `games` stacked on it.
    ///
    /// The folders are given oldest first: the last is searched first and is the game ``directory``. Names
    /// are matched ignoring case. `id1` and repeated names are left out, as in vkQuake's
    /// `COM_ResetGameDirectories` (`common.c`), so a repeated name keeps its first place.
    ///
    /// ```swift
    /// let files = try GameFileSystem(directory: quakeFolder, games: ["quoth", "mymod"])
    /// files.gameNames  // ["quoth", "mymod"]
    /// ```
    ///
    /// - Parameters:
    ///   - selected: The `id1` folder, or the folder that contains `id1`.
    ///   - games: The names of game folders beside `id1`, oldest first. An empty array is the base game.
    /// - Throws: `MalformedDataError` when a name is forbidden (see ``isForbiddenGameName(_:)``) or no such
    ///   folder exists, or when a pack is malformed; an error from the file system when a folder can't be
    ///   listed. The folder that contains `id1` is listed even when `games` is empty.
    public init(directory selected: URL, games: [String]) throws {
        let base = try Self.layer(at: try Self.gameDirectory(for: selected))
        let siblings = try Self.contents(of: base.directory.deletingLastPathComponent())
        var layers = [base]
        var names: [String] = []
        for game in games where game.lowercased() != "id1" && !names.contains(game.lowercased()) {
            guard !Self.isForbiddenGameName(game), let folder = Self.file(named: game.lowercased(), in: siblings),
                Self.isDirectory(folder)
            else {
                throw MalformedDataError(
                    file: game, section: "game directory", offset: 0, reason: "no such game folder")
            }
            layers.insert(try Self.layer(at: folder.resolvingSymlinksInPath().standardizedFileURL), at: 0)
            names.append(game.lowercased())
        }
        directory = layers[0].directory
        self.layers = layers
        gameNames = names
    }

    /// The mod folders stacked on `id1`, in lower case and oldest first; empty for the base game.
    ///
    /// The last name is the folder searched first. `id1` and repeated names are left out.
    public let gameNames: [String]

    /// The search path as vkQuake prints it for `game`: `id1`, or the stacked folders joined by `;`.
    ///
    /// For example `quoth;mymod`, where `mymod` is searched first.
    ///
    /// - Complexity: O(*n*), where *n* is the number of stacked folders.
    public var gameDescription: String { gameNames.isEmpty ? "id1" : gameNames.joined(separator: ";") }

    /// Reads a directory's numbered packs into a layer.
    ///
    /// The packs must be numbered consecutively from 0; a gap ends the search, as in WinQuake.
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
    /// - Returns: The file's bytes, with the pack, the game folder and the priority it came from.
    /// - Throws: `MalformedDataError` when `path` is invalid (empty, `.` or `..` components, a backslash or a
    ///   zero byte) or no layer has the file; an error from the file system when a loose file can't be read.
    public func file(_ path: String) throws -> GameFile {
        guard Self.isValidRelativePath(path) else {
            throw MalformedDataError(file: path, section: "game directory", offset: 0, reason: "invalid relative path")
        }
        for (index, layer) in layers.enumerated() {
            let priority = layers.count - 1 - index
            let folder = layer.directory.lastPathComponent
            for pack in layer.packs {
                if let contents = pack.contents(of: path) {
                    return GameFile(
                        path: path, contents: contents, source: pack.name, folder: folder, priority: priority)
                }
            }
            if let url = Self.looseFile(path, in: layer.directory) {
                return GameFile(
                    path: path, contents: try Data(contentsOf: url), source: folder, folder: folder, priority: priority)
            }
        }
        throw MalformedDataError(file: path, section: "game directory", offset: 0, reason: "file not found")
    }

    /// Returns where a loose file is on disk, searching each stacked folder in turn and `id1` last.
    ///
    /// This is for files that are streamed rather than read whole, such as music. Packs aren't searched, and a
    /// folder at `path` doesn't count as a file. A file that is a symbolic link to somewhere else is found.
    ///
    /// - Parameter path: A path relative to the game directory.
    /// - Returns: The file's URL, or `nil` if the path is invalid or no layer has a loose file there.
    public func looseFileURL(_ path: String) -> URL? {
        guard Self.isValidRelativePath(path) else { return nil }
        return layers.lazy.compactMap { Self.looseFile(path, in: $0.directory) }.first
    }

    /// Returns every loose file found among `paths`, each game folder in full before the next.
    ///
    /// The folders are taken in search order, the last stacked first and `id1` last, and within a folder
    /// `paths` are taken in the order given. This is for a file that may come in several formats, such as a
    /// music track.
    ///
    /// - Parameter paths: Candidate paths relative to the game directory. Invalid ones are skipped.
    /// - Returns: The URLs of the files that exist, in search order.
    public func looseFileURLs(anyOf paths: [String]) -> [URL] {
        let paths = paths.filter(Self.isValidRelativePath)
        return layers.flatMap { layer in paths.compactMap { Self.looseFile($0, in: layer.directory) } }
    }

    /// Returns where a loose file inside a directory is, or `nil` if there isn't one.
    ///
    /// A loose file may be a link to anywhere, as WinQuake and vkQuake open it with `fopen`. The path itself
    /// can't leave the folder: ``isValidRelativePath(_:)`` refuses `..` and empty components. A folder at
    /// `path` doesn't count as a file.
    ///
    /// - Parameters:
    ///   - path: A path relative to `directory`, already checked with ``isValidRelativePath(_:)``.
    ///   - directory: The folder to look in.
    /// - Returns: The file's standardised URL, with links left unresolved, or `nil`.
    private static func looseFile(_ path: String, in directory: URL) -> URL? {
        let url = directory.appending(path: path).standardizedFileURL
        var isDirectory: ObjCBool = false
        guard url.pathComponents.starts(with: directory.pathComponents),
            FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue
        else { return nil }
        return url
    }

    // MARK: Directory discovery

    /// Returns the folder that holds the game's packs, given the folder the player chose.
    ///
    /// The chosen folder is used if it has a `pak0.pak`; otherwise its `id1` subfolder is used if it has one.
    ///
    /// - Parameter selected: The folder the player chose.
    /// - Returns: The resolved `id1` folder, or `selected`, resolved, when it has a `pak0.pak` or no `id1` is
    ///   inside it.
    /// - Throws: An error from the file system when `selected` can't be listed.
    static func gameDirectory(for selected: URL) throws -> URL {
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
    static func contents(of directory: URL) throws -> [URL] {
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
    static func file(named name: String, in listing: [URL]) -> URL? {
        listing.first { $0.lastPathComponent == name }
            ?? listing.first { $0.lastPathComponent.lowercased() == name }
    }

    /// Returns `true` if `url` is a folder; otherwise, `false`.
    ///
    /// - Parameter url: The item to test.
    /// - Returns: Whether the item is a directory. Unreadable items count as no.
    static func isDirectory(_ url: URL) -> Bool {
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
