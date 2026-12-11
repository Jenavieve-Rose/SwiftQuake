// SPDX-License-Identifier: GPL-2.0-or-later
// 2.0 audit A12.3: every decoder Phase 12 adds or widens survives 10,000 mutated inputs without a trap.
import Foundation
import QuakeFoundation
import QuakeTestSupport
import Testing

@testable import QuakeAssets

@Suite("Decoder fuzzing", .tags(.fuzz))
struct DecoderFuzzTests {
    private static func room() throws -> [UInt8] {
        let url = try #require(Bundle.module.url(forResource: "room", withExtension: "bsp", subdirectory: "Fixtures"))
        return [UInt8](try Data(contentsOf: url))
    }

    /// One lump of the room, by its header index.
    private static func lump(_ index: Int, of map: [UInt8]) -> [UInt8] {
        let data = Data(map)
        let offset = data.int32(at: 4 + 8 * index)
        return Array(map[offset..<offset + data.int32(at: 8 + 8 * index)])
    }

    @Test("BSP29, 2PSB and BSP2 maps", arguments: ["BSP29 classic", "BSP29 extended", "2PSB", "BSP2"])
    func maps(layout: String) throws {
        let room = try Self.room()
        let seed: [UInt8] =
            switch layout {
            case "2PSB": [UInt8](WideBSP.bsp2rmq.widen(Data(room)))
            case "BSP2": [UInt8](WideBSP.bsp2.widen(Data(room)))
            default: room
            }
        let profile: EngineProfile = layout == "BSP29 classic" ? .classic : .extended
        var mutator = ByteMutator(seed: UInt64(layout.utf8.count) &* 7919)
        mutator.run(seed) { bytes in
            (try? BSPMap(data: Data(bytes), file: "fuzz.bsp", profile: profile)) != nil
        }
    }

    @Test("External .ent, .lit and .vis files", arguments: ["ent", "lit", "vis rows", "vis leaves"])
    func sidecars(kind: String) throws {
        let room = try Self.room()
        let file = { (bytes: [UInt8]) in BSPSidecars.File(path: "maps/fuzz.\(kind)", bytes: Data(bytes)) }
        let seed: [UInt8] =
            switch kind {
            case "ent": Self.lump(0, of: room)
            case "lit": Array("QLIT".utf8) + [1, 0, 0, 0]
            case "vis rows": Self.lump(4, of: room)
            default: Self.lump(10, of: room)
            }
        var mutator = ByteMutator(seed: UInt64(kind.utf8.count) &* 104_729)
        mutator.run(seed) { bytes in
            var sidecars = BSPSidecars()
            switch kind {
            case "ent": sidecars.entities = file(bytes)
            case "lit": sidecars.colouredLighting = file(bytes)
            case "vis rows":
                sidecars.visibility = .init(rows: file(bytes), leaves: file(Self.lump(10, of: room)))
            default: sidecars.visibility = .init(rows: file(Self.lump(4, of: room)), leaves: file(bytes))
            }
            return (try? BSPMap(data: Data(room), file: "fuzz.bsp", profile: .extended, sidecars: sidecars)) != nil
        }
    }

    /// The `.lit` and `.vis` files as `GameFileSystem` finds and checks them: `Mod_LoadLighting`'s header and size
    /// rules and `Mod_FindVisibilityExternal`'s walk over its entries. Each mutation is written to disk and searched
    /// for.
    @Test("External .lit and .vis files on disk", arguments: ["lit", "vis"])
    func sidecarFiles(kind: String) throws {
        let room = try Self.room()
        let install = TemporaryInstall()
        try install.folder("id1")
        try install.write(Data(room), to: "id1/maps/room.bsp")
        var seed: [UInt8]
        if kind == "lit" {
            seed = Array("QLIT".utf8) + [1, 0, 0, 0]
        } else {
            let leaves = Self.lump(10, of: room)
            var body = Data()
            body.append32(1)
            body.append(0x1f)
            body.append32(leaves.count)
            body.append(contentsOf: leaves)
            var entry = Data("room.bsp".utf8) + Data(count: 24)
            entry.append32(body.count)
            seed = [UInt8](entry + body)
        }
        var mutator = ByteMutator(seed: kind == "lit" ? 333 : 444)
        mutator.run(seed) { bytes in
            try? install.write(Data(bytes), to: "id1/maps/room.\(kind)")
            guard let files = try? GameFileSystem(directory: install.root.appending(path: "id1")),
                let map = try? files.file("maps/room.bsp")
            else { return false }
            let sidecars = files.sidecars(forMap: map, isLevel: true)
            return (try? BSPMap(data: map.contents, file: map.path, profile: .extended, sidecars: sidecars)) != nil
        }
    }

    /// A WAD of mip textures, with a WAD3 palette when `signature` is `WAD3`.
    private static func wad(_ signature: String) -> [UInt8] {
        var texture = Data("fuzz".utf8) + Data(count: 12)
        for value: Int32 in [16, 16, 40, 296, 360, 376] { texture.overwriteAppending(value) }
        texture += Data((0..<340).map { UInt8(truncatingIfNeeded: $0) })
        if signature == "WAD3" {
            texture.overwriteAppending(UInt16(256))
            texture += Data((0..<768).map { UInt8(truncatingIfNeeded: $0 * 7) })
        }
        var data = Data(signature.utf8) + Data(count: 8)
        var directory = Data()
        for (name, type) in [("fuzz", UInt8(signature == "WAD3" ? 67 : 68)), ("conchars", UInt8(68))] {
            directory.overwriteAppending(Int32(data.count))
            directory.overwriteAppending(Int32(texture.count))
            directory.overwriteAppending(Int32(texture.count))
            directory += Data([type, 0, 0, 0]) + Data(name.utf8) + Data(count: 16 - name.utf8.count)
            data += texture
        }
        data.overwrite(Int32(2), at: 4)
        data.overwrite(Int32(data.count), at: 8)
        return [UInt8](data + directory)
    }

    @Test("WAD2 and WAD3 archives", arguments: ["WAD2", "WAD3"])
    func wads(signature: String) {
        var mutator = ByteMutator(seed: signature == "WAD2" ? 2 : 3)
        mutator.run(Self.wad(signature)) { bytes in
            let external = ExternalWAD(path: "fuzz.wad", data: Data(bytes))
            let archive = try? WADArchive(data: Data(bytes), file: "fuzz.wad")
            return external != nil || archive != nil
        }
    }

    @Test("Pack files")
    func packs() {
        var data = Data("PACK".utf8) + Data(count: 8)
        let contents = [("maps/fuzz.bsp", Data(repeating: 9, count: 40)), ("progs.dat", Data(repeating: 3, count: 24))]
        var directory = Data()
        for (name, bytes) in contents {
            directory += Data(name.utf8) + Data(count: 56 - name.utf8.count)
            directory.overwriteAppending(Int32(data.count))
            directory.overwriteAppending(Int32(bytes.count))
            data += bytes
        }
        data.overwrite(Int32(data.count), at: 4)
        data.overwrite(Int32(directory.count), at: 8)
        var mutator = ByteMutator(seed: 64)
        mutator.run([UInt8](data + directory)) { bytes in
            (try? PackFile(data: Data(bytes), name: "fuzz.pak")) != nil
        }
    }
}
