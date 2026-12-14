// SPDX-License-Identifier: GPL-2.0-or-later
// vkQuake 1.37's `Mod_LoadTextures` and `Mod_LoadWadTexture` for the extended profile (2.0 chunks 12.2 and 12.5).
import Foundation
import QuakeFoundation

extension BSPMap {
    /// The largest texture the extended profile accepts, in texels.
    ///
    /// vkQuake allocates whatever size the header says; a size this large is a corrupt file, not a
    /// texture. A width and height whose product would pass this limit throw `MalformedDataError`.
    static let largestTexture = 1 << 26

    /// Returns a texture decoded as vkQuake's `Mod_LoadTextures` keeps it, or `nil` when it has no size.
    ///
    /// A width or height of zero leaves the texture out. A first mip offset of zero names a texture in the
    /// level's WADs, and when no WAD supplies it vkQuake falls back to the bytes after the header, as for
    /// any other texture. Sizes need not be multiples of 16. vkQuake draws mip 0 from the bytes straight
    /// after the header, whatever the stored offset, and makes the smaller levels itself.
    ///
    /// ```swift
    /// let record = try lump.subreader(at: offset, length: lump.count - offset, section: "textures")
    /// let texture = try BSPMap.extendedTexture(record, wads: sidecars.wads)
    /// ```
    ///
    /// - Parameters:
    ///   - record: A reader positioned at the texture's header and running to the end of the lump.
    ///   - wads: The level's external WADs, searched in order when the first mip offset is zero.
    /// - Returns: The texture, or `nil` when its width or height is zero.
    /// - Throws: `MalformedDataError` when the name or header can't be read, or the width and height are
    ///   negative or larger than ``largestTexture`` allows.
    static func extendedTexture(_ record: BinaryReader, wads: [ExternalWAD]) throws -> Texture? {
        var reader = record
        let name = try reader.readFixedLengthString(byteCount: 16)
        let width = Int(try reader.readInt(as: Int32.self))
        let height = Int(try reader.readInt(as: Int32.self))
        let levelOffsets = try [4 of Int] { _ in Int(try reader.readInt(as: Int32.self)) }
        guard width != 0, height != 0 else { return nil }
        try reader.require(
            width > 0 && height > 0 && width <= largestTexture / height, "invalid dimensions for \(name)")
        if levelOffsets[0] == 0, let texture = try wadTexture(named: name, in: wads) { return texture }
        // The record runs to the end of the lump; copy only what mip 0 and the stored levels can reach.
        var needed = width * height / 64 * 85
        for level in 1..<Texture.mipLevelCount where levelOffsets[level] >= 40 {
            needed = max(needed, levelOffsets[level] - 40 + max(width >> level, 1) * max(height >> level, 1))
        }
        let bytes = record.bytes
        let body = Array(bytes.dropFirst(40).prefix(needed))
        return texture(name: name, width: width, height: height, offsets: levelOffsets, body: body, available: nil)
    }

    /// Returns the texture a WAD supplies for `name`, following vkQuake's `Mod_LoadWadTexture`.
    ///
    /// The first WAD holding the name decides. The lump must be a mip texture (or, in a WAD3, a mip texture
    /// with a palette) of non-zero size; otherwise vkQuake warns and uses the BSP's texture, and this
    /// returns `nil`. Reads past the end of the WAD give zero bytes, as vkQuake's zeroed buffer does. A WAD3
    /// texture's palette is stored in the result's `palette`.
    ///
    /// ```swift
    /// let texture = try BSPMap.wadTexture(named: "wall", in: [first, second])
    /// ```
    ///
    /// - Parameters:
    ///   - name: The texture name to look up.
    ///   - wads: The WADs to search, in priority order.
    /// - Returns: The texture, or `nil` when no WAD holds a usable one.
    /// - Throws: `MalformedDataError` when the lump's width and height are negative or too large.
    static func wadTexture(named name: String, in wads: [ExternalWAD]) throws -> Texture? {
        guard let (wad, lump) = wads.lazy.compactMap({ wad in wad.lump(named: name).map { (wad, $0) } }).first,
            lump.type == ExternalWAD.miptexType || wad.isHalfLife && lump.type == ExternalWAD.paletteMiptexType
        else { return nil }
        let bytes = [UInt8](wad.data)
        // fread past the end of the file leaves the rest of vkQuake's zeroed buffer as it was.
        func byte(_ index: Int) -> UInt8 { bytes.indices.contains(index) ? bytes[index] : 0 }
        func int32(_ index: Int) -> Int {
            Int(Int32(bitPattern: (0..<4).reversed().reduce(UInt32(0)) { $0 << 8 | UInt32(byte(index + $1)) }))
        }
        let header = lump.offset
        let width = int32(header + 16)
        let height = int32(header + 20)
        guard width != 0, height != 0 else { return nil }
        guard width > 0, height > 0, width <= largestTexture / height else {
            throw MalformedDataError(
                file: wad.path, section: lump.name, offset: header, reason: "invalid dimensions for \(name)")
        }
        let textureName = String(decoding: (0..<16).map { byte(header + $0) }.prefix { $0 != 0 }, as: UTF8.self)
        let hasPalette = wad.isHalfLife && lump.type == ExternalWAD.paletteMiptexType
        var length = width * height / 64 * 85
        let texels = length
        if hasPalette {
            if length + 2 <= lump.size {
                length += 3 * (Int(byte(header + length)) | Int(byte(header + length + 1)) << 8)
            }
            length += 2
        }
        length = min(length, lump.size)
        let body = (0..<length).map { byte(header + 40 + $0) }
        var texture = Self.texture(
            name: textureName, width: width, height: height, offsets: [4 of Int] { int32(header + 24 + 4 * $0) },
            body: body, available: length)
        if hasPalette {
            // vkQuake sizes its buffer from a count read 40 bytes early (`filepos + pixels`) but draws with the count
            // after the texels; past that buffer it reads whatever memory follows. The palette is read from the file
            // where it is, which is what vkQuake draws whenever its read stays inside its buffer.
            let start = header + 40 + texels
            let colours = Int(byte(start)) | Int(byte(start + 1)) << 8
            texture.palette = (0..<colours * 3).map { byte(start + 2 + $0) }
        }
        return texture
    }

    /// Returns a texture built from `body` the way vkQuake fills its buffer.
    ///
    /// Mip 0 is the first width × height bytes of `body`, zero past the end (vkQuake's buffer is zeroed and
    /// holds at most `width × height / 64 × 85` bytes). A smaller level is read where its offset points
    /// when it fits, else point-sampled from mip 0 with ``pointSampled(_:width:level:size:)``.
    ///
    /// - Parameters:
    ///   - name: The texture's name.
    ///   - width: The width of mip 0, in texels.
    ///   - height: The height of mip 0, in texels.
    ///   - offsets: Each mip level's stored offset from the start of the record, which is 40 bytes before
    ///     the start of `body`.
    ///   - body: The bytes after the record's 40-byte header.
    ///   - available: The most bytes of mip 0 to take, or `nil` for the whole of `width × height / 64 × 85`.
    /// - Returns: The texture, with four mip levels.
    private static func texture(
        name: String, width: Int, height: Int, offsets: [4 of Int], body: [UInt8], available: Int?
    ) -> Texture {
        let held = min(body.count, available ?? width * height / 64 * 85, width * height)
        var base = Array(body[0..<held])
        base.append(contentsOf: repeatElement(0, count: width * height - held))
        var levels = [base]
        for level in 1..<Texture.mipLevelCount {
            let size = (max(width >> level, 1), max(height >> level, 1))
            let start = offsets[level] - 40
            if start >= 0, size.0 * size.1 <= body.count - start {
                levels.append(Array(body[start..<start + size.0 * size.1]))
            } else {
                levels.append(pointSampled(base, width: width, level: level, size: size))
            }
        }
        return Texture(name: name, width: width, height: height, mipLevels: [4 of [UInt8]] { levels[$0] })
    }
}
