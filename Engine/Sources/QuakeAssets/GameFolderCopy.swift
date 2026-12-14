// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

/// Copies the player's Quake folder into SwiftQuake's own library, so the game runs from a copy it controls.
///
/// Every folder beside `id1` (`id1` itself, mission packs and mods) is copied whole into a folder of the same name,
/// in lower case, inside the library: packs, music, maps, progs and the rest. Files the library already holds are
/// never replaced, so settings and saves written there survive the next copy. Hidden files are skipped. On the
/// same volume APFS clones each file, so the copy takes no extra space until one side changes.
///
/// The library can already hold another version of a game, such as the original release when the player now
/// chooses the 2021 remaster. Adding files to it would mix the two, so nothing is copied for such a game and
/// ``conflictingGames`` names it; the game should then run from the player's own folder.
///
/// Creating a value only plans the copy: it lists the files that are missing from the library, so a caller can
/// show the size before starting. ``perform(progress:)`` then copies them.
///
/// ```swift
/// let copy = try GameFolderCopy(from: quakeFolder, into: libraryFolder)
/// print(copy.items.count, copy.totalBytes)
/// try copy.perform { copiedBytes in print(copiedBytes) }
/// ```
public struct GameFolderCopy: Sendable {
    /// One file still to copy.
    ///
    /// Items are made by ``GameFolderCopy/init(from:into:)``, in folder order and then path order.
    public struct Item: Sendable, Equatable {
        /// The file in the player's Quake folder.
        public let source: URL

        /// Where the copy goes inside the library.
        public let destination: URL

        /// The file's size in bytes, or 0 if it couldn't be read.
        public let size: Int64
    }

    /// The files that still need copying; empty when the library already has everything.
    public let items: [Item]

    /// The names of the game folders that the library holds in another version, in folder order.
    ///
    /// A game is another version when the library has a pack of the same name and a different size.
    public let conflictingGames: [String]

    /// The combined size of ``items`` in bytes.
    ///
    /// - Complexity: O(*n*), where *n* is the number of items.
    public var totalBytes: Int64 { items.reduce(0) { $0 + $1.size } }

    /// Creates a plan listing the files of `selected` that `library` does not have yet.
    ///
    /// The plan is empty when `selected` is the library or inside it.
    ///
    /// - Parameters:
    ///   - selected: The folder that holds `id1`, or `id1` itself.
    ///   - library: SwiftQuake's own library folder.
    /// - Throws: `MalformedDataError` when `selected` has no usable game folder, or an error from the file
    ///   system when a folder can't be listed.
    public init(from selected: URL, into library: URL) throws {
        let source = try GameFileSystem(directory: selected).directory.deletingLastPathComponent()
        let library = library.resolvingSymlinksInPath().standardizedFileURL
        // Choosing the library itself, or a folder inside it, has nothing to copy.
        guard !source.pathComponents.starts(with: library.pathComponents) else {
            items = []
            conflictingGames = []
            return
        }
        var items: [Item] = []
        var conflictingGames: [String] = []
        for folder in try Self.visibleContents(of: source) where Self.isDirectory(folder) {
            let target = library.appending(path: folder.lastPathComponent.lowercased(), directoryHint: .isDirectory)
            let files = Self.files(in: folder)
            guard !Self.hasOtherVersion(of: files, in: target) else {
                conflictingGames.append(target.lastPathComponent)
                continue
            }
            items += files.compactMap { file in
                let relative = file.pathComponents.dropFirst(folder.pathComponents.count).joined(separator: "/")
                let destination = target.appending(path: relative)
                guard !FileManager.default.fileExists(atPath: destination.path) else { return nil }
                return Item(source: file, destination: destination, size: Self.size(of: file))
            }
        }
        self.items = items
        self.conflictingGames = conflictingGames
    }

    /// Copies every item, reporting the bytes copied so far after each file.
    ///
    /// Each file lands whole or not at all.
    ///
    /// Each file is copied to a hidden temporary name beside its destination and then moved into place, and
    /// a failure removes the temporary file.
    ///
    /// - Parameter progress: Called on the calling thread after each file with the total bytes copied so far.
    /// - Throws: An error from the file system when a folder can't be created or a file can't be copied or
    ///   moved. Files copied before the error stay in the library.
    public func perform(progress: (Int64) -> Void = { _ in }) throws {
        var copied: Int64 = 0
        for item in items {
            let folder = item.destination.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let partial = folder.appending(path: ".\(item.destination.lastPathComponent).\(UUID().uuidString).part")
            try FileManager.default.copyItem(at: item.source, to: partial)
            do {
                try FileManager.default.moveItem(at: partial, to: item.destination)
            } catch {
                try? FileManager.default.removeItem(at: partial)
                throw error
            }
            copied += item.size
            progress(copied)
        }
    }

    /// Returns `true` if the library's copy of a game has a pack of the same name and another size; otherwise,
    /// `false`.
    ///
    /// Only sizes are compared, because reading packs of hundreds of megabytes at every launch would be slow.
    ///
    /// - Parameters:
    ///   - files: The files of the player's game folder.
    ///   - target: The game's folder in the library.
    /// - Returns: Whether the library holds another version of the game.
    private static func hasOtherVersion(of files: [URL], in target: URL) -> Bool {
        files.contains { file in
            guard file.pathExtension.lowercased() == "pak" else { return false }
            let copied = target.appending(path: file.lastPathComponent)
            return FileManager.default.fileExists(atPath: copied.path) && size(of: copied) != size(of: file)
        }
    }

    /// Returns the entries of a folder, leaving out hidden ones.
    ///
    /// - Parameter folder: The folder to list.
    /// - Returns: The standardised URLs of its visible entries.
    /// - Throws: An error from the file system when the folder can't be listed.
    private static func visibleContents(of folder: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles
        ).map { $0.standardizedFileURL }
    }

    /// Returns every regular, visible file beneath `folder`.
    ///
    /// Links are not followed.
    ///
    /// - Parameter folder: The folder to walk.
    /// - Returns: The files' standardised URLs, sorted by path.
    private static func files(in folder: URL) -> [URL] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey]
        guard
            let walker = FileManager.default.enumerator(
                at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants])
        else { return [] }
        return walker.compactMap { $0 as? URL }.filter { file in
            let values = try? file.resourceValues(forKeys: Set(keys))
            return values?.isRegularFile == true && values?.isSymbolicLink != true
        }.map { $0.standardizedFileURL }.sorted { $0.path < $1.path }
    }

    /// Returns `true` if `url` is a folder; otherwise, `false`.
    ///
    /// - Parameter url: The item to test.
    /// - Returns: Whether the item is a directory. Unreadable items count as no.
    private static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
    }

    /// Returns the size of a file in bytes.
    ///
    /// - Parameter file: The file to measure.
    /// - Returns: Its size, or 0 if it can't be read.
    private static func size(of file: URL) -> Int64 {
        Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
    }
}
