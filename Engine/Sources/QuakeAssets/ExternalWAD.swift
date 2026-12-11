// SPDX-License-Identifier: GPL-2.0-or-later
// The texture WADs a level names in its worldspawn `wad` key, read as vkQuake 1.37 reads them (2.0 chunk 12.5):
// `W_LoadWadList`, `W_AddWadFile` and `Mod_LoadWadTexture`. Quake's `WAD2` and Half-Life's `WAD3` are both read; a
// WAD3 texture carries its own palette. A level's BSP texture whose first mip offset is 0 is taken from these.
import Foundation
import QuakeFoundation

public struct ExternalWAD: Sendable, Equatable {
    public struct Lump: Sendable, Equatable {
        /// Lowercased and cut at the first NUL or 16 bytes, as `W_CleanupName` leaves it.
        public let name: String
        public let offset: Int
        public let size: Int
        public let type: UInt8
    }

    static let miptexType: UInt8 = 68  // TYP_MIPTEX
    static let paletteMiptexType: UInt8 = 67  // TYP_MIPTEX_PALETTE, Half-Life

    public let path: String
    public let isHalfLife: Bool
    public let data: Data
    public let lumps: [Lump]

    /// `W_AddWadFile`: `nil`, as vkQuake warns and skips the file, when it is not a WAD or has no lumps. A lump that
    /// runs past the end is cut as vkQuake cuts it.
    public init?(path: String, data: Data) {
        let bytes = [UInt8](data)
        func int32(_ offset: Int) -> Int? {
            guard offset >= 0, offset + 4 <= bytes.count else { return nil }
            return Int(Int32(bitPattern: bytes[offset..<offset + 4].reversed().reduce(0) { $0 << 8 | UInt32($1) }))
        }
        guard bytes.count >= 12, bytes[0...2].elementsEqual("WAD".utf8), bytes[3] == 0x32 || bytes[3] == 0x33,
            let count = int32(4), let table = int32(8), count > 0, table >= 0
        else { return nil }
        var lumps: [Lump] = []
        // vkQuake reads the table with fread, so entries past the end of the file are zero: nameless and empty, so
        // no lookup can find one. They are left out, which keeps a corrupt count of two billion from allocating
        // two billion of them.
        for index in 0..<min(count, max(0, bytes.count - table + 31) / 32) {
            let entry = table + index * 32
            let field = { (offset: Int) in int32(entry + offset) ?? 0 }
            var offset = field(0)
            let diskSize = field(4)
            var size = field(8)
            let type = entry + 12 < bytes.count ? bytes[entry + 12] : 0
            let nameBytes = (0..<16).map { entry + 16 + $0 < bytes.count ? bytes[entry + 16 + $0] : 0 }
            let length = bytes.count
            if offset + size > length && !(offset + diskSize > length) { size = diskSize }
            if offset < 0 || size < 0 || offset + size > length {
                if offset > length || size < 0 {
                    offset = 0
                    size = max(0, size - offset)
                } else {
                    size = max(0, size - offset)
                }
            }
            lumps.append(Lump(name: Self.cleanName(nameBytes), offset: offset, size: size, type: type))
        }
        self.path = path
        isHalfLife = bytes[3] == 0x33
        self.data = data
        self.lumps = lumps
    }

    /// `W_CleanupName`: up to 16 bytes, stopping at a NUL, with A–Z lowercased.
    static func cleanName(_ bytes: some Sequence<UInt8>) -> String {
        let kept = bytes.prefix(16).prefix { $0 != 0 }.map { (0x41...0x5a).contains($0) ? $0 + 0x20 : $0 }
        return String(decoding: kept, as: UTF8.self)
    }

    /// `W_GetLumpinfo`: the first lump with the name.
    func lump(named name: String) -> Lump? {
        let clean = Self.cleanName(Array(name.utf8))
        return lumps.first { $0.name == clean }
    }

    /// `W_LoadWadList`'s name handling: each `;`-separated entry reduced to its base name (`COM_FileBase`, which
    /// writes `?model?` for a name shorter than two characters, an empty entry included) with `.wad` added. The list
    /// ends at the end of the text, so a trailing `;` adds nothing.
    public static func fileNames(inWadKey value: String) -> [String] {
        var names: [String] = []
        var entries = value.split(separator: ";", omittingEmptySubsequences: false)
        if entries.last?.isEmpty == true { entries.removeLast() }
        for entry in entries {
            let characters = Array(entry.utf8)
            let slash = (characters.lastIndex { $0 == 0x2f || $0 == 0x5c }).map { $0 + 1 } ?? 0
            let dot = characters.lastIndex(of: 0x2e) ?? characters.count
            let base = dot - slash < 2 ? "?model?" : String(decoding: characters[slash..<dot], as: UTF8.self)
            names.append(base.hasSuffix(".wad") ? base : base + ".wad")
        }
        return names
    }
}
