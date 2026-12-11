// SPDX-License-Identifier: GPL-2.0-or-later
// The `-game` search path of id Software's WinQuake common.c (COM_InitFilesystem, COM_AddGameDirectory).
import Foundation
import QuakeAssets
import QuakeFoundation
import QuakeTestSupport
import Testing

@Suite("Mission packs", .tags(.retailData), .enabled(if: RetailData.isAvailable, "needs Game Files/id1"))
struct MissionPackTests {
    private let base: URL

    init() throws {
        base = try #require(RetailData.directory)
    }

    @Test("Game folders beside id1 that hold a pack are offered, id1 first")
    func listsGames() {
        let games = GameFileSystem.games(in: base)
        #expect(games.first == "id1")
        for game in ["hipnotic", "rogue"]
        where FileManager.default.fileExists(
            atPath: base.deletingLastPathComponent().appending(path: game + "/pak0.pak").path)
        {
            #expect(games.contains(game))
        }
        #expect(!games.dropFirst().contains("id1"))
    }

    @Test("The mission pack's files come first, then id1's", arguments: ["hipnotic", "rogue"])
    func searchesGameFirst(game: String) throws {
        let folder = base.deletingLastPathComponent().appending(path: game)
        try #require(FileManager.default.fileExists(atPath: folder.appending(path: "pak0.pak").path))
        let files = try GameFileSystem(directory: base, game: game)
        #expect(files.directory.lastPathComponent.lowercased() == game)
        let id1 = try GameFileSystem(directory: base)
        #expect(try files.file("progs.dat").contents != id1.file("progs.dat").contents)
        // The base game's pictures are still found beneath the mission pack.
        #expect(try files.file("gfx/palette.lmp").contents == id1.file("gfx/palette.lmp").contents)
        #expect(files.packs.count == id1.packs.count + 1)
    }

    @Test("Music is found loose, the game's folder first")
    func findsMusic() throws {
        let files = try GameFileSystem(directory: base, game: "id1")
        let url = files.looseFileURLs(anyOf: ["wav", "ogg", "flac", "mp3", "m4a"].map { "music/track02." + $0 }).first
        if FileManager.default.fileExists(atPath: base.appending(path: "music").path) { #expect(url != nil) }
        #expect(files.looseFileURL("../id1/music/track02.wav") == nil)
    }

    @Test("The game folder says which pack's engine rules apply, as Quakespasm decides from -game")
    func detectsMissionPack() throws {
        #expect(try GameFileSystem(directory: base).missionPack == nil)
        #expect(try GameFileSystem(directory: base, game: "id1").missionPack == nil)
        for pack in MissionPack.allCases
        where FileManager.default.fileExists(
            atPath: base.deletingLastPathComponent().appending(path: pack.rawValue + "/pak0.pak").path)
        {
            #expect(try GameFileSystem(directory: base, game: pack.rawValue).missionPack == pack)
        }
    }

    @Test("An unknown game folder is refused")
    func refusesUnknown() {
        #expect(throws: MalformedDataError.self) { try GameFileSystem(directory: base, game: "nonesuch") }
        #expect(throws: MalformedDataError.self) { try GameFileSystem(directory: base, game: "../id1") }
    }
}
