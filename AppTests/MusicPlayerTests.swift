// SPDX-License-Identifier: GPL-2.0-or-later
// Chunk 8.5: CD tracks come from `music/trackNN` in any format Core Audio reads; a missing track is silence.
import Foundation
import QuakeAssets
import QuakeTestSupport
import Testing

@testable import SwiftQuake

@Suite("Music", .tags(.retailData), .enabled(if: RetailData.isAvailable))
@MainActor
struct MusicPlayerTests {
    private static func player(game: String = "id1") throws -> MusicPlayer {
        MusicPlayer(files: try GameFileSystem(directory: try #require(RetailData.directory), game: game))
    }

    @Test("A level's track plays from the music folder, in the first format present")
    func findsTrack() throws {
        let folder = try #require(RetailData.directory)
        let first = try #require(
            MusicPlayer.extensions.first { ext in
                FileManager.default.fileExists(atPath: folder.appending(path: "music/track04." + ext).path)
            })
        let music = try Self.player()
        music.play(track: 4, volume: 0)
        let url = try #require(music.trackURL)
        #expect(url.deletingPathExtension().lastPathComponent == "track04")
        #expect(url.pathExtension == first)
        music.stop()
        #expect(music.trackURL == nil)
    }

    @Test("No track, the data track and a missing track are silence", arguments: [0, 1, 99])
    func silence(track: Int) throws {
        let music = try Self.player()
        music.play(track: track, volume: 0)
        #expect(music.trackURL == nil)
    }

    @Test("A mission pack's own music comes before id1's")
    func missionPackFirst() throws {
        let folder = try #require(RetailData.directory)
        let pack = folder.deletingLastPathComponent().appending(path: "hipnotic")
        try #require(
            MusicPlayer.extensions.contains { ext in
                FileManager.default.fileExists(atPath: pack.appending(path: "music/track02." + ext).path)
            })
        let music = try Self.player(game: "hipnotic")
        music.play(track: 2, volume: 0)
        #expect(music.trackURL?.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == "hipnotic")
    }

    @Test("A mod's MP3 plays before id1's WAV of the same track")
    func modMP3() throws {
        let folder = try #require(RetailData.directory)
        let mod = folder.deletingLastPathComponent().appending(path: "immortal")
        try #require(FileManager.default.fileExists(atPath: mod.appending(path: "music/track02.mp3").path))
        let music = try Self.player(game: "immortal")
        music.play(track: 2, volume: 0)
        let url = try #require(music.trackURL)
        #expect(url.pathExtension == "mp3")
        #expect(url.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == "immortal")
    }

    @Test("A file that will not decode is passed over for the next format")
    func skipsUndecodable() throws {
        let folder = try #require(RetailData.directory)
        let mp3 = folder.deletingLastPathComponent().appending(path: "immortal/music/track02.mp3")
        try #require(FileManager.default.fileExists(atPath: mp3.path))
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let music = root.appending(path: "id1/music")
        try FileManager.default.createDirectory(at: music, withIntermediateDirectories: true)
        try Data("not audio".utf8).write(to: music.appending(path: "track05.wav"))
        try FileManager.default.copyItem(at: mp3, to: music.appending(path: "track05.mp3"))

        let player = MusicPlayer(files: try GameFileSystem(directory: root))
        player.play(track: 5, volume: 0)
        #expect(player.trackURL?.lastPathComponent == "track05.mp3")
    }

    @Test("WAV and Ogg come first, and every extension is tried once")
    func extensionOrder() {
        #expect(MusicPlayer.extensions.prefix(2) == ["wav", "ogg"])
        #expect(Set(MusicPlayer.extensions).count == MusicPlayer.extensions.count)
    }
}
