// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

/// Copies the player's Quake folder into SwiftQuake's own library, so the game runs from a copy it controls.
///
/// Every folder beside `id1` (`id1` itself, mission packs and mods) is copied whole into a folder of the same name,
/// in lower case, inside the library: packs, music, maps, progs and the rest. Files the library already holds are
/// never replaced, so settings and saves written there survive the next copy. Hidden files are skipped. On the
/// same volume APFS clones each file, so the copy takes no extra space until one side changes.
public struct GameFolderCopy: Sendable {
    /// One file still to copy.
    public struct Item: Sendable, Equatable {
        public let source: URL
        public let destination: URL
        public let size: Int64
    }

    public let items: [Item]
    public var totalBytes: Int64 { items.reduce(0) { $0 + $1.size } }

    /// The files of `selected` (the folder that holds `id1`, or `id1` itself) that `library` does not have yet.
    public init(from selected: URL, into library: URL) throws {
        let source = try GameFileSystem(directory: selected).directory.deletingLastPathComponent()
        let library = library.resolvingSymlinksInPath().standardizedFileURL
        // Choosing the library itself, or a folder inside it, has nothing to copy.
        guard !source.pathComponents.starts(with: library.pathComponents) else {
            items = []
            return
        }
        var items: [Item] = []
        for folder in try Self.visibleContents(of: source) where Self.isDirectory(folder) {
            let target = library.appending(path: folder.lastPathComponent.lowercased(), directoryHint: .isDirectory)
            items += Self.files(in: folder).compactMap { file in
                let relative = file.pathComponents.dropFirst(folder.pathComponents.count).joined(separator: "/")
                let destination = target.appending(path: relative)
                guard !FileManager.default.fileExists(atPath: destination.path) else { return nil }
                return Item(source: file, destination: destination, size: Self.size(of: file))
            }
        }
        self.items = items
    }

    /// Copies every item, reporting the bytes copied so far after each file. Each file lands whole or not at all.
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

    private static func visibleContents(of folder: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles
        ).map { $0.standardizedFileURL }
    }

    /// Every regular, visible file beneath `folder`. Links are not followed.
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

    private static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
    }

    private static func size(of file: URL) -> Int64 {
        Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
    }
}
