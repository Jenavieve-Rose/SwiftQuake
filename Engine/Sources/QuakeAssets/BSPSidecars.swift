// SPDX-License-Identifier: GPL-2.0-or-later
// The files vkQuake reads beside a map (2.0 chunk 12.4): coloured lighting (`.lit`), external visibility (`.vis`)
// and external entities (`.ent`), and the texture WADs a level names (chunk 12.5).
// `GameFileSystem.sidecars(forMap:isLevel:)` finds them with vkQuake's accept and reject rules
// (`Mod_LoadLighting`, `Mod_FindVisibilityExternal`, `Mod_LoadEntities`); `BSPMap` decodes and validates what it is
// given as if it had been in the map. Only the extended profile reads sidecars.
import Foundation
import QuakeFoundation

/// The files vkQuake reads beside a level, already found and read, for ``BSPMap`` to use in place of its own lumps.
///
/// ``GameFileSystem/sidecars(forMap:isLevel:readsWads:)`` makes one for a level when the extended profile
/// loads it. Each property is empty (`nil`, or an empty array) when no such file was found or vkQuake's rules
/// refused it; ``notes`` says which. ``BSPMap`` then decodes and validates what it is given as if it had been
/// part of the map. The classic profile never reads sidecars and uses an empty value.
///
/// ```swift
/// let sidecars = files.sidecars(forMap: file, isLevel: true)
/// let map = try BSPMap(data: file.contents, profile: .extended, sidecars: sidecars)
/// ```
public struct BSPSidecars: Sendable, Equatable {
    /// An external `.ent` file's text, which replaces the entity lump.
    public var entities: File?

    /// An external `.vis` entry, which replaces the map's visibility and leaves.
    public var visibility: ExternalVisibility?

    /// A `.lit` file's samples after its 8-byte header: red, green and blue for each mono sample.
    public var colouredLighting: File?

    /// The texture WADs the worldspawn names, in vkQuake's search order (the last named first).
    public var wads: [ExternalWAD] = []

    /// One line per sidecar found, accepted or refused and why, as vkQuake reports them.
    public var notes: [String] = []

    /// Bytes and the file they came from, for error messages.
    ///
    /// ``reader`` reads the bytes with the path as the file and section name, so a malformed sidecar is
    /// reported against the file it came from.
    public struct File: Sendable, Equatable {
        /// The search-path name the bytes were read from, such as `maps/start.lit`.
        public let path: String

        /// The file's contents, or the part of them the sidecar uses.
        public let bytes: Data

        /// Creates a file from its path and bytes.
        ///
        /// - Parameters:
        ///   - path: The search-path name the bytes were read from.
        ///   - bytes: The contents to keep.
        public init(path: String, bytes: Data) {
            self.path = path
            self.bytes = bytes
        }

        /// A reader over ``bytes`` that names ``path`` in its errors.
        var reader: BinaryReader { BinaryReader(bytes, file: path, section: path) }
    }

    /// A visibility lump and a BSP29 leaf lump from one `.vis` entry.
    ///
    /// Both lumps come from the matching entry of a `.vis` file. They replace the map's own visibility and
    /// leaf lumps, and exist only for version 29 maps, so the leaves are in BSP29's 28-byte layout.
    public struct ExternalVisibility: Sendable, Equatable {
        /// The visibility lump: the compressed rows that the leaves' `visibilityOffset` values index.
        public let rows: File

        /// The leaf lump, in version 29's record layout.
        public let leaves: File

        /// Creates an external visibility entry from its two lumps.
        ///
        /// - Parameters:
        ///   - rows: The visibility lump.
        ///   - leaves: The leaf lump.
        public init(rows: File, leaves: File) {
            self.rows = rows
            self.leaves = leaves
        }
    }

    /// Creates a value with no sidecars.
    public init() {}

    /// A Boolean value that indicates whether no sidecar was found: no entities, visibility, colour or WADs.
    public var isEmpty: Bool { entities == nil && visibility == nil && colouredLighting == nil && wads.isEmpty }
}

extension BSPMap {
    /// Returns the leaves of an external `.vis` entry, read as version 29 leaf records.
    ///
    /// External visibility exists only for version 29 maps, so the records always use that format's size.
    ///
    /// - Parameter file: The entry's leaf lump.
    /// - Returns: The decoded leaves.
    /// - Throws: `MalformedDataError` when the lump isn't a whole number of records or a record is invalid.
    static func decodeExternalLeaves(_ file: BSPSidecars.File) throws -> [Leaf] {
        var reader = file.reader
        let size = BSPFormat.bsp29.recordSize(of: .leaves)
        try reader.require(reader.count.isMultiple(of: size), "partial \(size)-byte record")
        return try (0..<reader.count / size).map { _ in try readLeaf(&reader, format: .bsp29) }
    }
}

/// Quake's 16-bit CRC (`crc.c`): CCITT polynomial 0x1021, initial value 0xffff, no final XOR.
///
/// vkQuake names a map's versioned entity file after the CRC of the map's entity lump (`<map>@<crc>.ent`),
/// so a file made for one version of a map isn't applied to another.
///
/// ```swift
/// QuakeCRC.block(Array("123456789".utf8))  // 0x29b1
/// ```
enum QuakeCRC {
    /// The 256 remainders of the CRC for each possible top byte, computed once.
    static let table: [UInt16] = (0..<256).map { index in
        var value = UInt16(index) << 8
        for _ in 0..<8 { value = value & 0x8000 != 0 ? (value << 1) ^ 0x1021 : value << 1 }
        return value
    }

    /// Returns the CRC of `bytes`.
    ///
    /// - Parameter bytes: The bytes to sum.
    /// - Returns: The 16-bit CRC; `0xffff` for no bytes.
    static func block(_ bytes: some Sequence<UInt8>) -> UInt16 {
        bytes.reduce(0xffff) { crc, byte in (crc << 8) ^ table[Int((crc >> 8) ^ UInt16(byte))] }
    }
}
