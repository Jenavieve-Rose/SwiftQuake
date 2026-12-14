// SPDX-License-Identifier: GPL-2.0-or-later
// Layout from id Software's WinQuake common.c (dpackheader_t, dpackfile_t).
import Foundation
import QuakeFoundation

/// One `.pak` archive: a `PACK` header, file data, and a directory of 64-byte entries.
///
/// The header gives the offset and length of the directory. Each directory entry holds a 56-byte path (zero
/// padded), then the file's offset and length as 32-bit integers. The pack keeps the archive's bytes and an
/// index from path to byte range, so ``contents(of:)`` is a lookup. ``GameFileSystem`` opens each `pakN.pak`
/// of a game folder as a pack.
///
/// ```swift
/// let pack = try PackFile(contentsOf: URL(filePath: "/Games/Quake/id1/pak0.pak"))
/// if let palette = pack.contents(of: "gfx/palette.lmp") { print(palette.count) }
/// ```
public struct PackFile: Sendable {
    /// The size of one directory entry in bytes: a path field, an offset and a length.
    static let directoryEntrySize = 64

    /// The size of the path field of a directory entry in bytes.
    static let pathFieldSize = 56

    /// The most entries a pack's directory may have.
    ///
    /// This is `MAX_FILES_IN_PACK` (`common.c`), the same in WinQuake and vkQuake. A pack with a larger
    /// directory is refused, where `COM_LoadPackFile` stops the game with `Sys_Error`.
    public static let maximumFileCount = 2048

    /// The pack's file name, such as `pak0.pak`.
    public let name: String

    /// The entries' paths, in directory order.
    ///
    /// Later duplicates of a path are ignored, as in WinQuake.
    public let paths: [String]

    /// The whole archive.
    private let data: Data

    /// The byte range in ``data`` of each entry's contents, by path.
    private let entries: [String: Range<Data.Index>]

    /// Opens a pack file on disk.
    ///
    /// The file is memory-mapped when the system allows it, so the pack isn't read into memory up front.
    ///
    /// - Parameter url: The `.pak` file's location.
    /// - Throws: An error from the file system when the file can't be read, or `MalformedDataError` when the
    ///   header, directory or an entry's range is invalid.
    public init(contentsOf url: URL) throws {
        try self.init(data: Data(contentsOf: url, options: .mappedIfSafe), name: url.lastPathComponent)
    }

    /// Creates a pack from the bytes of a `.pak` file.
    ///
    /// - Parameters:
    ///   - data: The whole file.
    ///   - name: The name to report in ``name`` and in errors.
    /// - Throws: `MalformedDataError` when the data doesn't start with `PACK`, the directory is out of
    ///   bounds, isn't a whole number of entries or has more than ``maximumFileCount`` of them, or an entry's
    ///   range lies outside the data.
    public init(data: Data, name: String) throws {
        var header = BinaryReader(data, file: name)
        try header.expectSignature("PACK")
        let directoryOffset = try header.readInt(as: Int32.self)
        let directoryLength = try header.readInt(as: Int32.self)
        try header.require(
            directoryOffset >= 12 && directoryLength.isMultiple(of: Self.directoryEntrySize),
            "invalid pack directory")
        try header.require(
            directoryLength / Self.directoryEntrySize <= Self.maximumFileCount,
            "more than \(Self.maximumFileCount) files")
        var directory = try BinaryReader(data, file: name).subreader(
            at: directoryOffset, length: directoryLength, section: "directory")

        let archive = BinaryReader(data, file: name)
        var paths: [String] = []
        var entries: [String: Range<Data.Index>] = [:]
        while !directory.isAtEnd {
            let path = try directory.readFixedLengthString(byteCount: Self.pathFieldSize)
            let offset = try directory.readInt(as: Int32.self)
            let length = try directory.readInt(as: Int32.self)
            let contents = try archive.subreader(at: offset, length: length, section: path).bytes
            guard entries[path] == nil else { continue }
            entries[path] = contents.startIndex..<contents.endIndex
            paths.append(path)
        }
        self.name = name
        self.data = data
        self.paths = paths
        self.entries = entries
    }

    /// Returns the contents of an entry.
    ///
    /// - Parameter path: The entry's path as stored in the pack. The match is exact, including case.
    /// - Returns: The entry's bytes, or `nil` if the pack has no such entry.
    public func contents(of path: String) -> Data? {
        entries[path].map { data[$0] }
    }
}
