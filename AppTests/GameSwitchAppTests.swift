// SPDX-License-Identifier: GPL-2.0-or-later
// The app half of vkQuake's `game` command (COM_SwitchGame), approved for 2.0 in D-29 (chunk 12.1).
import Foundation
import QuakeClient
import QuakeCommands
import QuakeHost
import QuakeMetalRenderer
import QuakeTestSupport
import Testing

@testable import SwiftQuake

@Suite("Switching game", .tags(.retailData), .enabled(if: RetailData.isAvailable), .serialized)
@MainActor
struct GameSwitchAppTests {
    @Test("game at the console writes the configuration and hands the window the new search path")
    func switchesFromConsole() throws {
        let support = FileManager.default.temporaryDirectory.appending(path: "SwiftQuakeTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: support) }
        let harness = try GameLoopTests.Harness(renderer: .software, support: support)
        var switchedTo: String?
        harness.controller.onSwitchGame = { switchedTo = $0 }
        harness.press(.escape)
        if harness.controller.keyDestination != .console { harness.press(Key(number: UInt8(ascii: "`"))) }
        #expect(harness.controller.keyDestination == .console)
        harness.type("volume 0.3")
        harness.press(.enter)
        harness.type("game hipnotic")
        harness.press(.enter)
        #expect(harness.run(until: { switchedTo != nil }, limit: 30))
        #expect(switchedTo == "hipnotic")
        let configs =
            FileManager.default.enumerator(at: support, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.lastPathComponent == "config.cfg" } ?? []
        #expect(try configs.contains { try String(contentsOf: $0, encoding: .utf8).contains("volume \"0.3\"") })
        // The window starts the next game from the same choice with the new folder.
        let next = try GameLoopTests.Harness(renderer: .software, support: support, game: try #require(switchedTo))
        #expect(next.controller.choice.game == "hipnotic")
        #expect(next.controller.session.requestedGames == nil)
    }
}
