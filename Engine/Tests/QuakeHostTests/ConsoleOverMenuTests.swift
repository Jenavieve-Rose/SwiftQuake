// SPDX-License-Identifier: GPL-2.0-or-later
// The console key over a menu, a SwiftQuake addition: WinQuake's M_Keydown (menu.c) swallows it. Host_Map_f
// (host_cmd.c) removes the console before the level loads, and Con_ToggleConsole_f (console.c) toggles it in the
// level that follows.
import QuakeAssets
import QuakeClient
import QuakeCommands
import QuakeTestSupport
import Testing

@testable import QuakeHost

@Suite("Console over menus", .tags(.retailData), .enabled(if: RetailData.isAvailable))
struct ConsoleOverMenuTests {
    static let consoleKey = Key(number: UInt8(ascii: "`"))

    static func press(_ key: Key, in session: inout GameSession) {
        session.enqueue(.key(KeyEvent(key: key, isPressed: true)))
        session.enqueue(.key(KeyEvent(key: key, isPressed: false)))
        session.advance(by: ScriptedPlay.frameDuration)
    }

    static func type(_ text: String, in session: inout GameSession) {
        for character in text.utf8 { press(Key(number: character), in: &session) }
        press(.enter, in: &session)
    }

    @Test("The console key opens the console over the main menu; a map typed there closes it")
    func consoleOverMainMenu() throws {
        let assets = try GameAssets(directory: try #require(RetailData.directory))
        var session = try GameSession(assets: assets)
        session.start(scripts: ScriptedPlay.PackScriptsOnly(files: assets.files))
        // quake.rc runs first; the console key is bound as config.cfg binds it.
        session.advance(by: ScriptedPlay.frameDuration)
        session.enqueue("bind \"`\" \"toggleconsole\"\n")
        session.advance(by: ScriptedPlay.frameDuration)
        #expect(session.host.interpreter.bindings[Self.consoleKey] == "toggleconsole")
        session.openMainMenu()
        session.advance(by: ScriptedPlay.frameDuration)
        #expect(session.keyDestination == .menu)
        Self.press(Self.consoleKey, in: &session)
        #expect(session.keyDestination == .console)
        Self.type("map e1m1", in: &session)
        for _ in 0..<400 where !session.client.isSignedOn {
            session.advance(by: ScriptedPlay.frameDuration)
        }
        #expect(session.client.isSignedOn)
        #expect(session.keyDestination == .game)
        Self.press(Self.consoleKey, in: &session)
        #expect(session.keyDestination == .console)
        Self.press(Self.consoleKey, in: &session)
        #expect(session.keyDestination == .game)
    }
}
