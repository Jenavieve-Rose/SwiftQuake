// SPDX-License-Identifier: GPL-2.0-or-later
// 2.0 chunk 12.4: the `.lit`, `.ent` and `.vis` files beside a map, with vkQuake 1.37's accept and reject rules
// (`Mod_LoadLighting`, `Mod_LoadEntities`, `Mod_FindVisibilityExternal`). T12.4 checks every installed `.lit`
// against vkQuake itself; these tests cover the rules no installed file reaches.
import Foundation
import QuakeFoundation
import Testing

@testable import QuakeAssets

@Suite("BSP sidecars")
struct BSPSidecarTests {
    private static func room() throws -> Data {
        let url = try #require(Bundle.module.url(forResource: "room", withExtension: "bsp", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    /// An install with the room at `maps/room.bsp` in `folder` and a mod stacked on `id1`.
    private static func install(mapIn folder: String = "mod") throws -> TemporaryInstall {
        let install = TemporaryInstall()
        try install.folder("id1")
        try install.folder("mod")
        try install.write(try room(), to: "\(folder)/maps/room.bsp")
        return install
    }

    private static func load(_ install: TemporaryInstall, isLevel: Bool = true) throws -> BSPMap {
        let files = try GameFileSystem(directory: install.root, game: "mod")
        let map = try files.file("maps/room.bsp")
        return try BSPMap(
            data: map.contents, file: map.path, profile: .extended,
            sidecars: files.sidecars(forMap: map, isLevel: isLevel))
    }

    /// A `.lit` header and `count` sample bytes. The room has no lighting, so a valid file is the header alone.
    private static func lit(version: Int32 = 1, count: Int = 0, signature: String = "QLIT") -> Data {
        var data = Data(signature.utf8)
        data.overwriteAppending(version)
        return data + Data(repeating: 7, count: count)
    }

    @Test("A .lit from the map's folder or above is used; one from a folder beneath is refused")
    func lightingPriority() throws {
        let same = try Self.install()
        try same.write(Self.lit(), to: "mod/maps/room.lit")
        let accepted = try Self.load(same)
        #expect(accepted.colouredLighting == [])
        #expect(accepted.sidecarNotes == ["maps/room.lit loaded"])

        let above = try Self.install(mapIn: "id1")
        try above.write(Self.lit(), to: "mod/maps/room.lit")
        #expect(try Self.load(above).colouredLighting == [])

        let beneath = try Self.install()
        try beneath.write(Self.lit(), to: "id1/maps/room.lit")
        let refused = try Self.load(beneath)
        #expect(refused.colouredLighting == nil)
        #expect(refused.sidecarNotes == ["ignored maps/room.lit from a gamedir with lower priority"])
    }

    @Test(
        "A .lit with the wrong signature, version or size is refused",
        arguments: [
            (lit(signature: "QLIX"), "Corrupt .lit file (old version?), ignoring"),
            (lit(version: 2), "Unknown .lit file version (2)"),
            (lit(count: 3), "Outdated .lit file (maps/room.lit should be 8 bytes, not 11)"),
        ])
    func lightingRefused(file: Data, note: String) throws {
        let install = try Self.install()
        try install.write(file, to: "mod/maps/room.lit")
        let map = try Self.load(install)
        #expect(map.colouredLighting == nil)
        #expect(map.sidecarNotes == [note])
        #expect(map.lighting.isEmpty, "the mono lighting is the map's own")
    }

    @Test("Quake's CRC is CCITT with an initial value of 0xffff")
    func crc() {
        #expect(QuakeCRC.block(Array("123456789".utf8)) == 0x29b1)
        #expect(QuakeCRC.block([UInt8]()) == 0xffff)
    }

    private static let entities = "{\n\"classname\" \"worldspawn\"\n}\n{\n\"classname\" \"info_notnull\"\n}\n"

    /// The versioned name vkQuake looks for first: the CRC of the entity lump without its final NUL.
    private static func versionedEntityPath() throws -> String {
        let bytes = try room()
        let offset = bytes.int32(at: 4)
        let length = bytes.int32(at: 8)
        return "maps/room@" + String(format: "%04x", QuakeCRC.block(bytes[offset..<offset + length - 1])) + ".ent"
    }

    @Test("A versioned .ent is used from any folder; an unversioned one only from the map's folder or above")
    func externalEntities() throws {
        let versioned = try Self.install()
        try versioned.write(Self.entities, to: "id1/" + Self.versionedEntityPath())
        try versioned.write("{\n\"classname\" \"worldspawn\"\n}\n", to: "mod/maps/room.ent")
        let map = try Self.load(versioned)
        #expect(map.entities.map(\.className) == ["worldspawn", "info_notnull"])

        let unversioned = try Self.install()
        try unversioned.write(Self.entities, to: "mod/maps/room.ent")
        #expect(try Self.load(unversioned).entities.last?.className == "info_notnull")

        let beneath = try Self.install()
        try beneath.write(Self.entities, to: "id1/maps/room.ent")
        let refused = try Self.load(beneath)
        #expect(refused.entities.last?.className == "info_player_start")
        #expect(refused.sidecarNotes == ["ignored maps/room.ent from a gamedir with lower priority"])
    }

    /// A `.vis` entry for the room: one row seen from every leaf, and the room's leaves pointing at it.
    private static func visEntry(named name: String = "room.bsp") throws -> Data {
        let bytes = try room()
        let leavesStart = bytes.int32(at: 4 + 8 * 10)
        var leaves = bytes.subdata(in: leavesStart..<leavesStart + bytes.int32(at: 8 + 8 * 10))
        for leaf in 0..<leaves.count / 28 { leaves.overwrite(Int32(0), at: leaf * 28 + 4) }
        var body = Data()
        body.append32(1)
        body.append(0x1f)
        body.append32(leaves.count)
        body.append(leaves)
        var entry = Data(name.utf8) + Data(count: 32 - name.utf8.count)
        entry.append32(body.count)
        return entry + body
    }

    @Test("An external .vis entry replaces the level's visibility and leaves, found by map name in either file")
    func externalVisibility() throws {
        let install = try Self.install()
        try install.write(try Self.visEntry(), to: "mod/maps/room.vis")
        let map = try Self.load(install)
        #expect(map.visibility == [0x1f])
        #expect(map.leaves.dropFirst().allSatisfy { $0.visibilityOffset == 0 })
        #expect(try map.potentiallyVisibleSet(fromLeaf: 1).bits == [0x1f])
        #expect(try Self.load(install, isLevel: false).visibility.isEmpty, "only the spawned level reads .vis")

        let gameFile = try Self.install()
        try gameFile.write(try Self.visEntry(named: "other.bsp") + Self.visEntry(named: "ROOM.BSP"), to: "mod/mod.vis")
        #expect(try Self.load(gameFile).visibility == [0x1f])

        let missing = try Self.install()
        try missing.write(try Self.visEntry(named: "other.bsp"), to: "mod/maps/room.vis")
        let fallback = try Self.load(missing)
        #expect(fallback.visibility.isEmpty)
        #expect(fallback.sidecarNotes == ["room.bsp not found in maps/room.vis"])

        let beneath = try Self.install()
        try beneath.write(try Self.visEntry(), to: "id1/maps/room.vis")
        #expect(try Self.load(beneath).visibility.isEmpty)
    }

    @Test("The classic profile reads no sidecars")
    func classicHasNone() throws {
        let install = try Self.install()
        try install.write(Self.lit(), to: "mod/maps/room.lit")
        let files = try GameFileSystem(directory: install.root, game: "mod")
        let map = try BSPMap(data: try files.file("maps/room.bsp").contents, file: "maps/room.bsp")
        #expect(map.colouredLighting == nil && map.sidecarNotes.isEmpty)
    }
}
