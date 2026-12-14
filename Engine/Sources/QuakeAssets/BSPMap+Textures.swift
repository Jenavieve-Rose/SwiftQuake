// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake model.c (Mod_LoadTextures) for classic and vkQuake 1.37's gl_model.c
// (Mod_LoadTextures) for extended.
import Foundation
import QuakeFoundation

extension BSPMap {
    // MARK: Textures

    /// Returns the textures of a level's texture lump, in directory order.
    ///
    /// The lump starts with a count and an offset for each texture; each offset names a 40-byte header
    /// followed by four mip levels. An offset of -1 marks a texture the level doesn't hold, and gives
    /// `nil` in the result. The classic profile follows WinQuake's `Mod_LoadTextures`; the extended
    /// profile follows vkQuake's (see ``extendedTexture(_:wads:)``).
    ///
    /// ```swift
    /// let textures = try BSPMap.decodeTextures(reader(for: .textures), profile: profile, wads: sidecars.wads)
    /// ```
    ///
    /// - Parameters:
    ///   - lump: The texture lump.
    ///   - profile: The engine profile, which chooses WinQuake's or vkQuake's rules.
    ///   - wads: The level's external WADs, used by the extended profile only.
    /// - Returns: One entry for each directory slot; `nil` for a missing or empty texture. An empty lump
    ///   gives an empty array.
    /// - Throws: `MalformedDataError` when the directory or a texture header is invalid.
    static func decodeTextures(
        _ lump: BinaryReader, profile: EngineProfile, wads: [ExternalWAD] = []
    ) throws -> [Texture?] {
        guard lump.count > 0 else { return [] }
        var directory = lump
        let count = try directory.readInt(as: Int32.self)
        try directory.validatedCount(count, recordSize: 4)
        // Each entry keeps a reader positioned on it, so a bad offset is reported where it is stored.
        let entries = try (0..<count).map { _ in (reader: directory, offset: try directory.readInt(as: Int32.self)) }
        // Each texture ends where the next one starts, or at the end of the lump.
        let starts = Set(entries.map(\.offset).filter { $0 >= 0 }).sorted()
        let ends = Dictionary(uniqueKeysWithValues: zip(starts, starts.dropFirst() + [lump.count]))
        let directoryEnd = 4 + count * 4
        return try entries.map { entry in
            let offset = entry.offset
            guard offset != -1 else { return nil }
            guard offset >= directoryEnd, let end = ends[offset] else {
                throw entry.reader.error("invalid miptexture offset \(offset)")
            }
            // vkQuake copies a texture's pixels without regard to where the next texture starts, and some models
            // (Quoth's `progs/box_l.bsp`) store mip levels that run on into it. Extended reads to the lump's end.
            let length = profile == .extended ? lump.count - offset : end - offset
            let record = try lump.subreader(at: offset, length: length, section: "textures")
            if profile == .extended { return try extendedTexture(record, wads: wads) }
            return try decodeTexture(record)
        }
    }

    /// Returns a texture read by WinQuake's rules: each size a multiple of 16, every mip level inside the record.
    ///
    /// - Parameter record: A reader over the texture's header and the bytes up to where the next texture starts.
    /// - Returns: The texture.
    /// - Throws: `MalformedDataError` when a size isn't a positive multiple of 16 or a mip level doesn't
    ///   fit in the record.
    private static func decodeTexture(_ record: BinaryReader) throws -> Texture? {
        var reader = record
        let name = try reader.readFixedLengthString(byteCount: 16)
        let width = try reader.readInt(as: UInt32.self)
        let height = try reader.readInt(as: UInt32.self)
        let levelOffsets = try [4 of Int] { _ in try reader.readInt(as: UInt32.self) }
        try reader.require(
            width > 0 && height > 0 && width.isMultiple(of: 16) && height.isMultiple(of: 16),
            "invalid dimensions for \(name)")
        let headerSize = 40
        var levels: [[UInt8]] = []
        for level in 0..<Texture.mipLevelCount {
            let offset = levelOffsets[level]
            let levelWidth = max(width >> level, 1)
            let levelHeight = max(height >> level, 1)
            let fits =
                offset >= headerSize && levelWidth <= record.count / levelHeight
                && levelWidth * levelHeight <= record.count - offset
            try reader.require(fits || level > 0 || offset >= headerSize, "invalid mip \(level) in \(name)")
            let pixels = try record.subreader(
                at: offset, length: levelWidth * levelHeight, section: "textures/\(name)/mip\(level)")
            levels.append(Array(pixels.bytes))
        }
        let mipLevels = [4 of [UInt8]] { levels[$0] }
        return Texture(name: name, width: width, height: height, mipLevels: mipLevels)
    }

    /// Returns every `2^level`-th texel of mip 0, for a smaller level the file doesn't hold whole.
    ///
    /// - Parameters:
    ///   - base: The texels of mip 0, row by row.
    ///   - width: The width of mip 0, in texels.
    ///   - level: The mip level to build, from 1 to 3.
    ///   - size: The width and height of that level, in texels.
    /// - Returns: The level's texels, row by row.
    static func pointSampled(_ base: [UInt8], width: Int, level: Int, size: (Int, Int)) -> [UInt8] {
        (0..<size.1).flatMap { row in (0..<size.0).map { column in base[(row << level) * width + (column << level)] } }
    }
}
