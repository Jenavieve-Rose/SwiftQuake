// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeAssets
import QuakeTestSupport
import Testing

@testable import QuakeHost

/// T10.1 and T10.2: the campaign checkpoint of every level matches the C reference's, pinned in
/// `Fixtures/campaign-v1.tsv` by `Reference/verify_campaign.py`. Each level is started with `+map`, the player
/// is put in every secret, every rune and the exit, and fire is pressed through the intermission: the secrets
/// found, the runes (`serverflags`), the intermission kind and the next level must all agree.
@Suite("Campaign checkpoints", .tags(.retailData, .parity), .enabled(if: RetailData.isAvailable))
struct CampaignTests {
    static let levels = (try? RetailData.campaignCheckpoints()) ?? []

    @Test("The fixture covers every id1 level and both mission packs")
    func fixtureCoversEveryLevel() {
        let games = Dictionary(grouping: Self.levels, by: \.game).mapValues(\.count)
        #expect(games == ["id1": 38, "hipnotic": 18, "rogue": 17])
        /// A column of a level's rows: 5 is `serverflags`, 6 the intermission kind.
        func column(_ index: Int, of map: String) -> Set<String> {
            let table = Self.levels.first { $0.map == map }?.table ?? ""
            return Set(
                table.split(separator: "\n").dropFirst().map {
                    String($0.split(separator: "\t", omittingEmptySubsequences: false)[index])
                })
        }
        for map in ["e1m7", "e2m6", "e3m6", "e4m7", "hip1m4", "hip2m5"] {
            #expect(column(6, of: map).contains("2"), "\(map) reaches its finale")
        }
        for (rune, map) in [("1", "e1m7"), ("2", "e2m6"), ("4", "e3m6"), ("8", "e4m7")] {
            #expect(column(5, of: map).contains(rune), "\(map) gives rune \(rune)")
        }
    }

    @Test("T10.1, T10.2: every level's checkpoints match C", arguments: Self.levels.map { "\($0.game)/\($0.map)" })
    func checkpointsMatchC(_ level: String) throws {
        let parts = level.split(separator: "/").map(String.init)
        let (game, map) = (parts[0], parts[1])
        try #require(game == "id1" || RetailData.hasMissionPack(game), "\(game) is not beside id1")
        let expected = try #require(Self.levels.first { $0.game == game && $0.map == map }).table
        let directory = try #require(RetailData.directory)
        let assets = try GameAssets(files: GameFileSystem(directory: directory, game: game == "id1" ? nil : game))
        let recording = try ScriptedPlay.campaignRecording(assets: assets, map: map)
        #expect(recording.table == expected)
        // 2.0 chunk 11.3: the same run's datagrams equal the wire golden pinned at the v2 branch point.
        let line = WireGolden.line(name: "campaign/\(game)/\(map)", datagrams: recording.datagrams)
        #expect(line == WireGoldenTests.lines["campaign/\(game)/\(map)"])
    }
}
