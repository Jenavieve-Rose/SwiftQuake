// SPDX-License-Identifier: GPL-2.0-or-later
// The files vkQuake reads beside a map (2.0 chunk 12.4): coloured lighting (`.lit`), external visibility (`.vis`)
// and external entities (`.ent`), and the texture WADs a level names (chunk 12.5).
// `GameFileSystem.sidecars(forMap:isLevel:)` finds them with vkQuake's accept and reject rules
// (`Mod_LoadLighting`, `Mod_FindVisibilityExternal`, `Mod_LoadEntities`); `BSPMap` decodes and validates what it is
// given as if it had been in the map. Only the extended profile reads sidecars.
import Foundation
import QuakeFoundation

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
    public struct File: Sendable, Equatable {
        public let path: String
        public let bytes: Data

        public init(path: String, bytes: Data) {
            self.path = path
            self.bytes = bytes
        }

        var reader: BinaryReader { BinaryReader(bytes, file: path, section: path) }
    }

    /// A visibility lump and a BSP29 leaf lump from one `.vis` entry.
    public struct ExternalVisibility: Sendable, Equatable {
        public let rows: File
        public let leaves: File

        public init(rows: File, leaves: File) {
            self.rows = rows
            self.leaves = leaves
        }
    }

    public init() {}

    public var isEmpty: Bool { entities == nil && visibility == nil && colouredLighting == nil && wads.isEmpty }
}

extension BSPMap {
    /// The lump vkQuake reads a sidecar's leaves with: external visibility exists only for BSP29 maps.
    static func decodeExternalLeaves(_ file: BSPSidecars.File) throws -> [Leaf] {
        var reader = file.reader
        let size = BSPFormat.bsp29.recordSize(of: .leaves)
        try reader.require(reader.count.isMultiple(of: size), "partial \(size)-byte record")
        return try (0..<reader.count / size).map { _ in try readLeaf(&reader, format: .bsp29) }
    }
}

/// Quake's 16-bit CRC (`crc.c`): CCITT polynomial 0x1021, initial value 0xffff, no final XOR.
enum QuakeCRC {
    static let table: [UInt16] = (0..<256).map { index in
        var value = UInt16(index) << 8
        for _ in 0..<8 { value = value & 0x8000 != 0 ? (value << 1) ^ 0x1021 : value << 1 }
        return value
    }

    static func block(_ bytes: some Sequence<UInt8>) -> UInt16 {
        bytes.reduce(0xffff) { crc, byte in (crc << 8) ^ table[Int((crc >> 8) ^ UInt16(byte))] }
    }
}
