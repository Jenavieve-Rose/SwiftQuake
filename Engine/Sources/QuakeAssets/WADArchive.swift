// SPDX-License-Identifier: GPL-2.0-or-later
// Layout from id Software's WinQuake wad.h (wadinfo_t, lumpinfo_t).
import Foundation
import QuakeFoundation

/// A `WAD2` archive such as `gfx.wad`, which holds the HUD and menu pictures.
///
/// A `WAD2` file starts with a 12-byte header: the signature `WAD2`, the number of lumps and the offset of
/// the lump directory, each count and offset a little-endian `Int32`. The directory has one 32-byte entry
/// for each lump. The initializer reads the whole directory and copies every lump's bytes, so the archive
/// doesn't refer to the original `Data` afterwards. Lump names are lowercased, which makes lookups
/// case-insensitive. Compressed lumps aren't supported and are rejected.
///
/// ``GameAssets/wad(at:)`` loads one from the game directory, and `PictureLibrary` reads the status-bar
/// pictures and the `conchars` font sheet from it.
///
/// ```swift
/// let wad = try assets.wad()
/// let disc = try wad.picture(named: "DISC")
/// let font = wad.lump(named: "conchars")?.contents
/// ```
public struct WADArchive: Sendable {
    /// One named entry of the archive.
    ///
    /// A lump's bytes are stored uncompressed. How to read them depends on ``kind``.
    public struct Lump: Sendable {
        /// The lump's name, in lowercase, with the trailing zero bytes of the 16-byte name field removed.
        public let name: String

        /// What the lump holds, from the type byte of its directory entry.
        public let kind: WADLumpKind

        /// The lump's raw bytes, copied out of the file.
        public let contents: Data
    }

    /// The size of one directory entry in bytes: offset, stored size, size, type, compression, two
    /// padding bytes and the 16-byte name.
    static let directoryEntrySize = 32

    /// The size of the name field of a directory entry, in bytes.
    static let nameFieldSize = 16

    /// The file name the archive was read from, which errors quote.
    public let file: String

    /// Every lump, in the order of the file's directory.
    public let lumps: [Lump]

    /// Creates an archive from the bytes of a `WAD2` file.
    ///
    /// - Parameters:
    ///   - data: The whole file.
    ///   - file: The file's name, which the errors quote.
    /// - Throws: `MalformedDataError` when the signature isn't `WAD2`, the directory count or offset is
    ///   invalid or lies outside the file, a lump has an unknown type, a lump is compressed or its two
    ///   sizes differ, or a lump's bytes lie outside the file.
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
            guard let kind = WADLumpKind(rawValue: typeCode) else {
                throw directory.error("unknown lump type \(typeCode)")
            }
            let compression = try directory.readByte()
            try directory.skip(2)
            let name = try directory.readFixedLengthString(byteCount: Self.nameFieldSize).lowercased()
            try directory.require(compression == 0 && size == storedSize, "compressed or inconsistent lump \(name)")
            let contents = try archive.subreader(at: offset, length: storedSize, section: name).bytes
            return Lump(name: name, kind: kind, contents: contents)
        }
        self.file = file
    }

    /// Returns the first lump with the given name.
    ///
    /// ```swift
    /// let conchars = wad.lump(named: "CONCHARS")
    /// ```
    ///
    /// - Parameter name: The lump's name. The comparison ignores case.
    /// - Returns: The lump, or `nil` if the archive has none with that name.
    public func lump(named name: String) -> Lump? {
        let name = name.lowercased()
        return lumps.first { $0.name == name }
    }

    /// Returns a status-bar or menu picture lump decoded as an image.
    ///
    /// ```swift
    /// let picture = try wad.picture(named: "ram")
    /// ```
    ///
    /// - Parameter name: The lump's name. The comparison ignores case.
    /// - Returns: The decoded picture, with its pixels as palette indices.
    /// - Throws: `MalformedDataError` when there is no lump with that name or it isn't of kind
    ///   ``WADLumpKind/picture``, or when `IndexedImage` can't decode its bytes.
    public func picture(named name: String) throws -> IndexedImage {
        guard let lump = lump(named: name), lump.kind == .picture else {
            throw MalformedDataError(file: file, section: name, offset: 0, reason: "missing WAD picture")
        }
        return try IndexedImage(data: lump.contents, file: "\(file)/\(lump.name)")
    }
}
