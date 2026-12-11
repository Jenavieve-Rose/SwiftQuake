// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeAssets
import QuakeFoundation
import QuakeTestSupport
import Testing

@testable import QuakeHost

@Suite("Profile selection", .tags(.retailData), .enabled(if: RetailData.isAvailable))
struct ProfileSelectionTests {
    static func select(game: String? = nil, map: String, requestedProtocol: Int32 = 15) throws -> ProfileSelection {
        let directory = try #require(RetailData.directory)
        let assets = try GameAssets(files: GameFileSystem(directory: directory, game: game))
        return ProfileSelection.select(
            level: map, mapData: try assets.files.file("maps/\(map).bsp").contents,
            programData: try assets.files.file("progs.dat").contents, resources: assets,
            requestedProtocol: requestedProtocol)
    }

    @Test("Every retail level loads classic at protocol 15", arguments: ["start", "e1m1", "e2m3", "e4m8", "end"])
    func retailIsClassic(map: String) throws {
        let selection = try Self.select(map: map)
        #expect(selection == ProfileSelection(profile: .classic, protocolVersion: 15, reasons: []))
        #expect(selection.description == "profile classic\tprotocol 15")
    }

    /// The levels a game's own packs hold, leaving out the item models (`maps/b_*.bsp`).
    static func levels(in game: String) throws -> [String] {
        let directory = try #require(RetailData.directory)
        let files = try GameFileSystem(directory: directory, game: game == "id1" ? nil : game)
        return files.packedPaths.filter { path in
            path.hasPrefix("maps/") && path.hasSuffix(".bsp") && !path.hasPrefix("maps/b_")
                && (try? files.file(path).folder) == game
        }.map { String($0.dropFirst(5).dropLast(4)) }.sorted()
    }

    @Test("Every id1, hipnotic and rogue level selects classic (A12.2)", arguments: ["id1", "hipnotic", "rogue"])
    func everyRetailLevelIsClassic(game: String) throws {
        guard game == "id1" || RetailData.hasMissionPack(game) else { return }
        let levels = try Self.levels(in: game)
        #expect(levels.count >= (game == "id1" ? 38 : 15), "\(levels)")
        for level in levels {
            let selection = try Self.select(game: game == "id1" ? nil : game, map: level)
            #expect(selection.profile == .classic, "\(game) \(level): \(selection)")
        }
    }

    @Test("A BSP29 map only the extended loader reads selects extended and logs the classic error")
    func mapContentSelectsExtended() throws {
        let directory = try #require(RetailData.directory)
        let assets = try GameAssets(directory: directory)
        var data = Data(try assets.files.file("maps/e1m1.bsp").contents)
        let faces = Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4 + 8 * 7, as: Int32.self) })
        data[faces + 12] = 70  // Face 0's first light style, past WinQuake's 64.
        let selection = ProfileSelection.select(
            level: "e1m1", mapData: data, programData: try assets.files.file("progs.dat").contents, resources: assets)
        #expect(selection.profile == .extended)
        guard case .mapContent(let error) = try #require(selection.reasons.first) else {
            Issue.record("expected a map content reason, got \(selection.reasons)")
            return
        }
        #expect(error.contains("invalid light style"))
        #expect(selection.description.contains("classic map load fails"))
    }

    @Test("Asking for a newer protocol selects extended and says so")
    func protocolSettingSelectsExtended() throws {
        let selection = try Self.select(map: "e1m1", requestedProtocol: 999)
        #expect(selection.profile == .extended)
        #expect(selection.protocolVersion == 999)
        #expect(selection.reasons == [.protocolSetting(999)])
    }

    @Test("A BSP2 header selects extended before anything else is read")
    func mapFormatSelectsExtended() throws {
        let directory = try #require(RetailData.directory)
        let assets = try GameAssets(directory: directory)
        // A pack file's contents are a slice of the pack, so copy before editing the header.
        let data = Data("BSP2".utf8) + Data(try assets.files.file("maps/e1m1.bsp").contents.dropFirst(4))
        let selection = ProfileSelection.select(
            level: "e1m1", mapData: data, programData: try assets.files.file("progs.dat").contents, resources: assets)
        #expect(selection.reasons == [.mapFormat("BSP2")])
    }

    @Test("The mission packs stay classic: hip1m1's 668 lump entities fit, and checkextension is not a reason")
    func missionPacksAreClassic() throws {
        for (game, map) in [("hipnotic", "hip1m1"), ("rogue", "r1m1")] where RetailData.hasMissionPack(game) {
            #expect(try Self.select(game: game, map: map).profile == .classic, "\(game)")
        }
    }

    @Test(
        "Arcane Dimensions is extended: a BSP2 map and extension builtins", .tags(.modData),
        .enabled(if: ModData.isAvailable(.ad), ModData.skipReason(.ad)))
    func arcaneDimensionsIsExtended() throws {
        let selection = try Self.select(game: "ad", map: "ad_azad")
        #expect(selection.profile == .extended)
        #expect(selection.reasons.first == .mapFormat("BSP2"))
        #expect(selection.reasons.contains(.extensionBuiltin(name: "sprintf", number: 627)))
    }

    @Test(
        "Copper is extended: it calls clientstat", .tags(.modData),
        .enabled(if: ModData.isAvailable(.copper), ModData.skipReason(.copper)))
    func copperIsExtended() throws {
        let selection = try Self.select(game: "copper", map: "start")
        #expect(selection.reasons == [.extensionBuiltin(name: "clientstat", number: 232)])
    }

    @Test(
        "Dimension of the Past's progs do not load in classic", .tags(.modData),
        .enabled(if: ModData.isAvailable(.dopa), ModData.skipReason(.dopa)))
    func dopaIsExtended() throws {
        let selection = try Self.select(game: "dopa", map: "e5m1")
        #expect(selection.profile == .extended)
        guard case .programFormat = try #require(selection.reasons.first) else {
            Issue.record("expected a progs format reason, got \(selection.reasons)")
            return
        }
    }

    @Test(
        "The Immortal Lock's progs do not load in classic", .tags(.modData),
        .enabled(if: ModData.isAvailable(.immortal), ModData.skipReason(.immortal)))
    func immortalIsExtended() throws {
        let selection = try Self.select(game: "immortal", map: "immortal")
        #expect(selection.profile == .extended)
        guard case .programFormat = try #require(selection.reasons.first) else {
            Issue.record("expected a progs format reason, got \(selection.reasons)")
            return
        }
    }
}
