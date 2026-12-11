// SPDX-License-Identifier: GPL-2.0-or-later
// vkQuake 1.37's `game` command (COM_Game_f), approved for 2.0 in D-29 (chunk 12.1).
import Foundation
import QuakeAssets
import QuakeHost
import QuakeTestSupport
import Testing

@Suite("The game command", .tags(.retailData), .enabled(if: RetailData.isAvailable))
struct GameSwitchTests {
    private static func console(_ session: inout GameSession, _ text: String) -> String {
        session.enqueue(text)
        var output = ""
        for _ in 0..<4 { output += session.advance(by: 1.0 / 60)?.consoleOutput ?? "" }
        return output + session.takeConsoleOutput()
    }

    @Test("game prints the search path, refuses paths and the current game, and asks to switch otherwise")
    func switchesGame() throws {
        let assets = try GameAssets(directory: try #require(RetailData.directory))
        var session = try GameSession(assets: assets, transport: nil)
        session.start(scripts: ScriptedPlay.PackScriptsOnly(files: assets.files))
        #expect(Self.console(&session, "game\n").contains("\"game\" is \"id1\""))
        #expect(Self.console(&session, "game ../id1\n").contains("gamedir should be a single directory name"))
        #expect(Self.console(&session, "game id1\n").contains("\"game\" is already \"id1\""))
        #expect(session.requestedGames == nil)
        _ = Self.console(&session, "game mymod -quoth\n")
        #expect(session.requestedGames == ["quoth", "mymod"])
    }

    @Test("The shareware game cannot switch")
    func sharewareRefuses() throws {
        let assets = try GameAssets(directory: try #require(RetailData.directory))
        var session = try GameSession(assets: assets, transport: nil)
        session.start(scripts: ScriptedPlay.PackScriptsOnly(files: assets.files))
        session.setVariable(named: "registered", to: "0")
        #expect(Self.console(&session, "game hipnotic\n").contains("You must have the registered version"))
        #expect(session.requestedGames == nil)
    }
}
