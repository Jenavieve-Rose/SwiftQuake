// SPDX-License-Identifier: GPL-2.0-or-later
// Layout from id Software's WinQuake wad.h (wadinfo_t, lumpinfo_t).
import Foundation
import QuakeFoundation

/// A `WAD2` archive such as `gfx.wad`, which holds the HUD and menu pictures.
public struct WADArchive: Sendable {
    public enum LumpKind: UInt8, Sendable {
        case palette = 64
        case statusBarPicture = 66
        case mipTexture = 68
        case consolePicture = 69
    }

    public struct Lump: Sendable {
        public let name: String
        /// The raw type byte. Unknown types are kept so the archive can still be listed.
        public let typeCode: UInt8
        public let contents: Data

        public var kind: LumpKind? { LumpKind(rawValue: typeCode) }
    }

    static let directoryEntrySize = 32
    static let nameFieldSize = 16

    public let file: String
    public let lumps: [Lump]

    public init(data: Data, file: String) throws {
        var header = BinaryReader(data, file: file)
        try header.expectSignature("WAD2")
        let lumpCount = try header.readInt(as: Int32.self)
        let directoryOffset = try header.readInt(as: Int32.self)
        try header.require(lumpCount >= 0 && directoryOffset >= 12, "invalid WAD directory")
        let (directoryLength, overflow) = lumpCount.multipliedReportingOverflow(by: Self.directoryEntrySize)
        try header.require(!overflow, "invalid WAD directory")

        let archive = BinaryReader(data, file: file)
        var directory = try archive.subreader(at: directoryOffset, length: directoryLength, section: "directory")
        lumps = try (0..<lumpCount).map { _ in
            let offset = try directory.readInt(as: Int32.self)
            let storedSize = try directory.readInt(as: Int32.self)
            let size = try directory.readInt(as: Int32.self)
            let typeCode = try directory.readByte()
            let compression = try directory.readByte()
            try directory.skip(2)
            let name = try directory.readFixedLengthString(byteCount: Self.nameFieldSize).lowercased()
            try directory.require(compression == 0 && size == storedSize, "compressed or inconsistent lump \(name)")
            let contents = try archive.subreader(at: offset, length: storedSize, section: name).bytes
            return Lump(name: name, typeCode: typeCode, contents: contents)
        }
        self.file = file
    }

    public func lump(named name: String) -> Lump? {
        let name = name.lowercased()
        return lumps.first { $0.name == name }
    }

    /// Decodes a status-bar picture lump. Names are case-insensitive.
    public func picture(named name: String) throws -> IndexedImage {
        guard let lump = lump(named: name), lump.kind == .statusBarPicture else {
            throw MalformedDataError(file: file, section: name, offset: 0, reason: "missing WAD picture")
        }
        return try IndexedImage(data: lump.contents, file: "\(file)/\(lump.name)")
    }
}
