// SPDX-License-Identifier: GPL-2.0-or-later
import Darwin
import Foundation
import QuakeAssets
import QuakeClient
import QuakeFoundation
import QuakeServer
import QuakeTestSupport
import QuakeVM
import Testing

@testable import QuakeHost

/// The version 5 save file (8.4). The C cross-load (T8.2) runs in `Reference/verify_save.py`.
@Suite("Saved games")
struct SavedGameTests {
    static let sample = SavedGame(
        comment: SavedGame.comment(levelName: Array("the Slipgate Complex".utf8), killedMonsters: 0, totalMonsters: 23),
        spawnParameters: [4097, 100, 0, 25] + Array(repeating: 0, count: 12), skill: 1, levelName: "e1m1",
        time: Double(Float(3.35)),
        lightStyles: [Array("m".utf8), Array("mmnmmommommnonmmonqnmmo".utf8)]
            + Array(repeating: Array("m".utf8), count: 62),
        entityText: Array("{\n\"time\" \"3.333333\"\n}\n{\n}\n".utf8))

    @Test("The comment pads the level name, puts kills at column 22 and turns spaces into underscores")
    func comment() {
        #expect(String(decoding: Self.sample.comment, as: UTF8.self) == "the_Slipgate_Complex__kills:__0/_23____")
        #expect(Self.sample.title == "the Slipgate Complex  kills:  0/ 23    ")
    }

    @Test("A save reads back to the same values and the same bytes")
    func roundTrip() throws {
        let bytes = Self.sample.bytes
        #expect(
            String(decoding: bytes.prefix(60), as: UTF8.self).hasPrefix(
                "5\nthe_Slipgate_Complex__kills:__0/_23____\n4097.000000\n"))
        let read = try SavedGame(bytes: bytes, file: "s0.sav")
        #expect(read == Self.sample)
        #expect(read.bytes == bytes)
    }

    @Test("Saves from Quake 1.06 with a float skill load, and other versions are refused")
    func olderSaves() throws {
        var text = String(decoding: Self.sample.bytes, as: UTF8.self)
        text = text.replacingOccurrences(of: "\n1\ne1m1\n", with: "\n2.000000\ne1m1\n")
        #expect(try SavedGame(bytes: Array(text.utf8), file: "old.sav").skill == 2)
        #expect(throws: MalformedDataError.self) { try SavedGame(bytes: Array("4\nx\n".utf8), file: "v4.sav") }
    }

    @Test("A8.2: numbers are written and read with a decimal point whatever the locale")
    func localeIndependence() throws {
        let previous = String(cString: setlocale(LC_ALL, nil))
        defer { setlocale(LC_ALL, previous) }
        try #require(setlocale(LC_ALL, "de_DE.UTF-8") != nil)
        #expect(String(cString: localeconv().pointee.decimal_point) == ",")  // The C library now uses commas.
        let bytes = Self.sample.bytes
        #expect(String(decoding: bytes, as: UTF8.self).contains("\n4097.000000\n"))
        #expect(try SavedGame(bytes: bytes, file: "s0.sav") == Self.sample)
        #expect(CLocaleNumbers.double("1.5") == 1.5)
    }

    @Test(
        "Numbers parse as C's atof does",
        arguments: [
            ("1.5", 1.5), ("  -.5", -0.5), ("3e2x", 300), ("7.", 7), ("2e", 2), ("+.25e1", 2.5), ("abc", 0), ("", 0),
            ("-", 0), ("12 34", 12),
        ])
    func cNumbers(text: String, value: Double) {
        #expect(CLocaleNumbers.double(text) == value)
    }

    @Test("Save names get `.sav` unless they have an extension, and may not leave the folder")
    func names() {
        #expect(SaveDirectory.fileName(for: "s0") == "s0.sav")
        #expect(SaveDirectory.fileName(for: "quick.dat") == "quick.dat")
        #expect(SaveDirectory.fileName(for: "dir.x/s1") == "dir.x/s1.sav")
        #expect(!SaveDirectory.isAllowed("../s0"))
        #expect(!SaveDirectory.isAllowed("/tmp/s0"))
        #expect(SaveDirectory.isAllowed("s0"))
    }

    @Test("Saves are found in the settings folder first, then imported from the game folder")
    func importsFromGameFolder() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "SavedGameTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let saves = SaveDirectory(
            directory: root.appending(path: "support"), importDirectory: root.appending(path: "game"))
        try FileManager.default.createDirectory(at: root.appending(path: "game"), withIntermediateDirectories: true)
        try Data("5\nold\n".utf8).write(to: root.appending(path: "game/s0.sav"))
        #expect(saves.read("s0") == Array("5\nold\n".utf8))
        try saves.write(Array("5\nnew\n".utf8), as: "s0")
        #expect(saves.read("s0") == Array("5\nnew\n".utf8))
        #expect(saves.slotTitles(count: 2) == ["new", nil])
        #expect(try Data(contentsOf: root.appending(path: "game/s0.sav")) == Data("5\nold\n".utf8))
    }
}

/// T8.3, engine part: play, save, quit, start again, load, continue and change level.
@Suite("Save and resume", .tags(.retailData), .enabled(if: RetailData.isAvailable))
struct SaveAndResumeTests {
    @Test("A saved e1m1 resumes where it was saved and goes on to e1m2")
    func saveQuitResume() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "SaveAndResume-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let saves = SaveDirectory(directory: root)
        let assets = try GameAssets(directory: try #require(RetailData.directory))

        let saved = try playAndSave(assets: assets, saves: saves)
        let file = try SavedGame(bytes: try #require(saves.read("s0")), file: "s0.sav")
        #expect(file.title.hasPrefix("the Slipgate Complex  kills:  0/ 23"))
        #expect(file.levelName == "e1m1")

        // Quit: a new session, as after relaunching the app.
        var second = try GameSession(assets: assets)
        second.start(scripts: ScriptedPlay.PackScriptsOnly(files: assets.files))
        second.saveDirectory = saves
        second.enqueue("load s0\n")
        try run(&second) { $0.server != nil }
        let loaded = try #require(second.server)
        #expect(loaded.levelName == "e1m1")
        #expect(loaded.isPaused)  // Until the player is back in.
        #expect(loaded.time == file.time)
        let status = loaded.status(of: EntityID(1))
        let player = try BSPMap.Entity.blocks(in: file.entityText, file: "s0.sav")[2]
        let words = try #require(player.fields.first { $0.key == "origin" }).value.split(separator: " ")
        #expect(status.origin == SIMD3(words.map { CLocaleNumbers.float(String($0)) }))
        #expect([status.health, status.shells, status.items] == [saved.health, saved.shells, saved.items])
        try run(&second) { $0.client.isSignedOn }
        #expect(try #require(second.server).isPaused == false)

        second.enqueue("+forward\n")
        for _ in 0..<30 { second.advance(by: ScriptedPlay.frameDuration) }
        #expect(try #require(second.server).status(of: EntityID(1)).origin != saved.origin)
        #expect(second.lastError == nil)

        second.enqueue("-forward\nchangelevel e1m2\n")
        try run(&second) { $0.server?.levelName == "e1m2" && $0.client.isSignedOn }
        #expect(try #require(second.server).status(of: EntityID(1)).health == saved.health)
    }

    /// Plays e1m1 a little, lets the player come to rest and saves to `s0`; returns the player as saved.
    private func playAndSave(assets: GameAssets, saves: SaveDirectory) throws -> PlayerStatus {
        var session = try ScriptedPlay.retailSession(assets: assets)
        session.saveDirectory = saves
        try run(&session) { $0.client.isSignedOn }
        session.enqueue("+forward\n")
        for _ in 0..<60 { session.advance(by: ScriptedPlay.frameDuration) }
        session.enqueue("-forward\n")
        for _ in 0..<120 { session.advance(by: ScriptedPlay.frameDuration) }  // Friction stops the player.
        session.enqueue("save s0\n")
        try run(&session, untilPrinting: "done.\n")
        return try #require(session.server).status(of: EntityID(1))
    }

    private func run(_ session: inout GameSession, until done: (GameSession) -> Bool) throws {
        var frames = 0
        while !done(session) {
            frames += 1
            try #require(frames < 2_000, "Timed out")
            session.advance(by: ScriptedPlay.frameDuration)
            #expect(session.lastError == nil)
        }
    }

    private func run(_ session: inout GameSession, untilPrinting text: String) throws {
        var output = ""
        for _ in 0..<60 where !output.contains(text) {
            output += session.advance(by: ScriptedPlay.frameDuration)?.consoleOutput ?? ""
        }
        #expect(output.contains(text), "\(output)")
    }
}
