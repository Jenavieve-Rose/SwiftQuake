// SPDX-License-Identifier: GPL-2.0-or-later
// Chunk 8.6: the launcher's choices outlive the app.
import Foundation
import QuakeMetalRenderer
import Testing

@testable import SwiftQuake

@Suite("Launch settings")
@MainActor
struct LaunchSettingsTests {
    @Test("Folder, game, renderer and full screen are remembered; a first launch picks id1 and software")
    func remembers() throws {
        let suite = "SwiftQuakeTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let first = LaunchSettings(defaults: defaults)
        #expect(first.folder == nil)
        #expect(first.game == "id1")
        #expect(first.renderer == .software)
        #expect(!first.startsFullScreen)

        first.folder = URL(filePath: "/Games/Quake", directoryHint: .isDirectory)
        first.game = "rogue"
        first.renderer = .metal
        first.startsFullScreen = true

        let second = LaunchSettings(defaults: defaults)
        #expect(second.folder?.path == "/Games/Quake")
        #expect(second.game == "rogue")
        #expect(second.renderer == .metal)
        #expect(second.startsFullScreen)
    }

    @Test("T10.3: an empty remembered folder is no choice, so the launcher asks for the data folder")
    func emptyFolderIsNotChosen() throws {
        let suite = "SwiftQuakeTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("", forKey: "dataFolder")
        let settings = LaunchSettings(defaults: defaults)
        #expect(settings.folder == nil)
        let library = GameDataLibrary(environment: [:], remembered: settings.folder)
        #expect(library.status == .notChosen)
        #expect(library.folder == nil && library.games.isEmpty)
    }
}
