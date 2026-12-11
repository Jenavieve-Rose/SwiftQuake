// SPDX-License-Identifier: GPL-2.0-or-later
// vkQuake 1.37's rules for the files beside a level (2.0 chunk 12.4). Each sidecar comes from the search path; a
// `.lit`, an unversioned `.ent` or a `.vis` is refused when it comes from a folder beneath the map's (vkQuake's
// `path_id < mod->path_id`), so a mod's map is never lit or populated by a file left in `id1`.
import Foundation
import QuakeFoundation

extension GameFileSystem {
    /// The sidecars vkQuake loads with the brush model in `map` (`Mod_LoadBrushModel` with `external_ents` and
    /// `external_vis` at their default of 1). External visibility and texture WADs apply only to the level being
    /// spawned; `readsWads` overrides the second, as vkQuake ties it to the server's model name, not its map name.
    public func sidecars(forMap map: GameFile, isLevel: Bool, readsWads: Bool? = nil) -> BSPSidecars {
        var sidecars = BSPSidecars()
        let header = BSPHeader(map.contents)
        let base = String(map.path.dropLast(map.path.hasSuffix(".bsp") ? 4 : 0))
        loadLighting(base: base, map: map, mono: header.length(of: .lighting), into: &sidecars)
        loadEntities(base: base, map: map, lump: header.lump(.entities), into: &sidecars)
        if isLevel, BSPFormat(header: map.contents) == .bsp29 { loadVisibility(map: map, into: &sidecars) }
        if readsWads ?? isLevel {
            loadWads(entities: sidecars.entities?.bytes ?? header.lump(.entities), into: &sidecars)
        }
        return sidecars
    }

    /// `Mod_LoadWadFiles` with `wad_external_textures` at its default of 1: the first `wad` key of the worldspawn
    /// (a leading `_` and trailing spaces dropped from keys), each named WAD found at its base name, else under
    /// `gfx/`. vkQuake searches the last one named first, as `wads` lists them.
    private func loadWads(entities: Data, into sidecars: inout BSPSidecars) {
        guard let worldspawn = try? BSPMap.Entity.blocks(in: Array(entities), file: "entities").first,
            let value = worldspawn.fields.first(where: { field in
                var key = Substring(field.key)
                if key.hasPrefix("_") { key = key.dropFirst() }
                while key.hasSuffix(" ") { key = key.dropLast() }
                return key == "wad"
            })?.value
        else { return }
        for name in ExternalWAD.fileNames(inWadKey: value) {
            guard
                let (path, file) = [name, "gfx/" + name].lazy.compactMap({ path in
                    (try? self.file(path)).map { (path, $0) }
                }).first
            else { continue }
            guard let wad = ExternalWAD(path: path, data: file.contents) else {
                sidecars.notes.append("\(path) is not a valid WAD")
                continue
            }
            sidecars.wads.insert(wad, at: 0)
        }
    }

    /// `Mod_LoadLighting`: `QLIT`, version 1, and exactly three bytes for each byte of the map's lighting lump.
    private func loadLighting(base: String, map: GameFile, mono: Int, into sidecars: inout BSPSidecars) {
        let path = base + ".lit"
        guard let lit = try? self.file(path) else { return }
        let data = lit.contents
        let start = data.startIndex
        if lit.priority < map.priority {
            sidecars.notes.append("ignored \(path) from a gamedir with lower priority")
        } else if data.count < 8 || !data.prefix(4).elementsEqual("QLIT".utf8) {
            sidecars.notes.append("Corrupt .lit file (old version?), ignoring")
        } else if let version = data.littleEndianInt32(at: start + 4), version != 1 {
            sidecars.notes.append("Unknown .lit file version (\(version))")
        } else if data.count != 8 + mono * 3 {
            sidecars.notes.append("Outdated .lit file (\(path) should be \(8 + mono * 3) bytes, not \(data.count))")
        } else {
            sidecars.colouredLighting = BSPSidecars.File(path: path, bytes: data.dropFirst(8))
            sidecars.notes.append("\(path) loaded")
        }
    }

    /// `Mod_LoadEntities`: `<map>@<crc>.ent` from anywhere, else `<map>.ent` from the map's folder or above. The
    /// CRC covers the lump without its last byte, the terminating NUL.
    private func loadEntities(base: String, map: GameFile, lump: Data, into sidecars: inout BSPSidecars) {
        let crc = lump.isEmpty ? 0 : QuakeCRC.block(lump.dropLast())
        let versioned = base + "@" + String(format: "%04x", crc) + ".ent"
        let path: String
        let file: GameFile
        if let found = try? self.file(versioned) {
            (path, file) = (versioned, found)
        } else if let found = try? self.file(base + ".ent") {
            (path, file) = (base + ".ent", found)
            guard found.priority >= map.priority else {
                sidecars.notes.append("ignored \(path) from a gamedir with lower priority")
                return
            }
        } else {
            return
        }
        sidecars.entities = BSPSidecars.File(path: path, bytes: file.contents)
        sidecars.notes.append("Loaded external entity file \(path)")
    }

    /// `Mod_FindVisibilityExternal`: `maps/<map>.vis`, else `<game folder>.vis`, holding entries of a 32-byte map
    /// name and a length. The matching entry holds a visibility lump and a leaf lump, each after its length.
    private func loadVisibility(map: GameFile, into sidecars: inout BSPSidecars) {
        let name = String(map.path.split(separator: "/").last ?? "")
        let paths = ["maps/\(name.dropLast(4)).vis", "\(directory.lastPathComponent).vis"]
        guard let (path, file) = paths.lazy.compactMap({ path in (try? self.file(path)).map { (path, $0) } }).first
        else { return }
        guard file.priority >= map.priority else {
            sidecars.notes.append("ignored \(path) from a gamedir with lower priority")
            return
        }
        let data = file.contents
        var entry = data.startIndex
        while entry + 36 <= data.endIndex, let length = data.littleEndianInt32(at: entry + 32) {
            guard length > 0 else { return }  // A bad entry: the rest is not trusted.
            let entryName = data[entry..<entry + 32].prefix { $0 != 0 }
            if String(decoding: entryName, as: UTF8.self).lowercased() == name.lowercased() {
                guard let rows = data.lengthPrefixed(at: entry + 36), !rows.isEmpty,
                    let leaves = data.lengthPrefixed(at: rows.endIndex), !leaves.isEmpty
                else {
                    sidecars.notes.append("External VIS data failed, using standard vis.")
                    return
                }
                sidecars.visibility = .init(
                    rows: .init(path: path, bytes: Data(rows)), leaves: .init(path: path, bytes: Data(leaves)))
                sidecars.notes.append("found valid external .vis file for map in \(path)")
                return
            }
            entry += 36 + Int(length)
        }
        sidecars.notes.append("\(name) not found in \(path)")
    }
}

/// The fifteen lump ranges of a BSP header, read without validation: a sidecar lookup needs only the entity lump
/// and the lighting lump's length, and a malformed map fails in `BSPMap` with a proper error.
private struct BSPHeader {
    let data: Data

    init(_ data: Data) { self.data = data }

    func length(of lump: BSPMap.Lump) -> Int {
        Int(data.littleEndianInt32(at: data.startIndex + 8 + 8 * lump.rawValue) ?? 0)
    }

    func lump(_ lump: BSPMap.Lump) -> Data {
        guard let offset = data.littleEndianInt32(at: data.startIndex + 4 + 8 * lump.rawValue), offset >= 0
        else { return Data() }
        let length = length(of: lump)
        let start = data.startIndex + Int(offset)
        guard length > 0, start + length <= data.endIndex else { return Data() }
        return data[start..<start + length]
    }
}

extension Data {
    fileprivate func littleEndianInt32(at index: Index) -> Int32? {
        guard index >= startIndex, index + 4 <= endIndex else { return nil }
        return self[index..<index + 4].reversed().reduce(Int32(0)) { $0 << 8 | Int32($1) }
    }

    /// A 32-bit length followed by that many bytes; `nil` when the length is not positive or runs past the end.
    fileprivate func lengthPrefixed(at index: Index) -> Data? {
        guard let length = littleEndianInt32(at: index), length > 0, index + 4 + Int(length) <= endIndex
        else { return nil }
        return self[index + 4..<index + 4 + Int(length)]
    }
}
