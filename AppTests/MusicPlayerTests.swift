// SPDX-License-Identifier: GPL-2.0-or-later
// Chunk 8.5: CD tracks come from `music/trackNN.wav` or `.ogg`; a missing track is silence.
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

    @Test("A level's track plays from the music folder, the WAV before the Ogg")
    func findsTrack() throws {
        let folder = try #require(RetailData.directory)
        let music = try Self.player()
        music.play(track: 4, volume: 0)
        let url = try #require(music.trackURL)
        #expect(url.deletingPathExtension().lastPathComponent == "track04")
        let hasWAV = FileManager.default.fileExists(atPath: folder.appending(path: "music/track04.wav").path)
        #expect(url.pathExtension == (hasWAV ? "wav" : "ogg"))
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
        try #require(FileManager.default.fileExists(atPath: pack.appending(path: "music/track02.wav").path))
        let music = try Self.player(game: "hipnotic")
        music.play(track: 2, volume: 0)
        #expect(music.trackURL?.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == "hipnotic")
    }
}
