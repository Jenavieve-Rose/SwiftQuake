// SPDX-License-Identifier: GPL-2.0-or-later
// Layout from id Software's WinQuake common.c (dpackheader_t, dpackfile_t).
import Foundation
import QuakeFoundation

/// One `.pak` archive: a `PACK` header, file data, and a directory of 64-byte entries.
public struct PackFile: Sendable {
    static let directoryEntrySize = 64
    static let pathFieldSize = 56
    /// `MAX_FILES_IN_PACK`, the same in WinQuake and vkQuake: a larger directory is refused.
    public static let maximumFileCount = 2048

    public let name: String
    /// Entry paths in directory order. Later duplicates of a path are ignored, as in WinQuake.
    public let paths: [String]
    private let data: Data
    private let entries: [String: Range<Data.Index>]

    public init(contentsOf url: URL) throws {
        try self.init(data: Data(contentsOf: url, options: .mappedIfSafe), name: url.lastPathComponent)
    }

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

    public func contains(_ path: String) -> Bool { entries[path] != nil }

    public func contents(of path: String) -> Data? {
        entries[path].map { data[$0] }
    }
}
