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
/// Higher-numbered packs override lower ones, and any pack overrides a loose file.
public struct GameFileSystem: Sendable {
    public let directory: URL
    /// Packs in search order, highest number first.
    public let packs: [PackFile]

    public var packNames: [String] { packs.map(\.name) }

    public var packedPaths: [String] {
        Set(packs.flatMap(\.paths)).sorted()
    }

    /// Opens the game directory. Either the `id1` folder or the folder that contains it is accepted.
    public init(directory selected: URL) throws {
        let directory = try Self.gameDirectory(for: selected)
        let listing = try Self.contents(of: directory)
        var packs: [PackFile] = []
        // Packs must be numbered consecutively from 0. A gap ends the search, as in WinQuake.
        while let url = Self.file(named: "pak\(packs.count).pak", in: listing) {
            packs.append(try PackFile(contentsOf: url))
        }
        self.directory = directory
        self.packs = packs.reversed()
    }

    public func file(_ path: String) throws -> GameFile {
        guard Self.isValidRelativePath(path) else {
            throw MalformedDataError(file: path, section: "game directory", offset: 0, reason: "invalid relative path")
        }
        for pack in packs {
            if let contents = pack.contents(of: path) {
                return GameFile(path: path, contents: contents, source: pack.name)
            }
        }
        let url = directory.appending(path: path).resolvingSymlinksInPath().standardizedFileURL
        guard url.pathComponents.starts(with: directory.pathComponents),
            FileManager.default.fileExists(atPath: url.path)
        else {
            throw MalformedDataError(file: path, section: "game directory", offset: 0, reason: "file not found")
        }
        return GameFile(path: path, contents: try Data(contentsOf: url), source: directory.lastPathComponent)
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
