// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeCommands
import QuakeFoundation
import Testing

@testable import QuakeHost

@Suite("Game profile")
struct GameProfileTests {
    /// A temporary folder removed when the test ends.
    private final class TemporaryFolder {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        deinit { try? FileManager.default.removeItem(at: url) }

        func write(_ text: String, to path: String) throws {
            let file = url.appending(path: path)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
        }
    }

    @Test("Startup runs default, config, autoexec, then launch commands, and saves outside the game folder")
    func startupOrderAndSettingsOverlay() throws {
        let folder = TemporaryFolder()
        try folder.write("echo default\nbind w +forward\n", to: "id1/default.cfg")
        try folder.write("echo config\nsensitivity 2\n", to: "id1/config.cfg")
        try folder.write("echo autoexec\n", to: "id1/autoexec.cfg")
        let gameDirectory = folder.url.appending(path: "id1")
        let support = folder.url.appending(path: "support")
        let profile = GameProfile(gameDirectory: gameDirectory, supportDirectory: support)

        var host = GameHost()
        host.start(scripts: profile, launchArguments: ["-game", "id1", "+echo", "argument", "+sensitivity", "5"])
        let startupFrame = try host.requireFrame(after: 0.02)
        #expect(
            startupFrame.consoleOutput == """
                execing quake.rc
                execing default.cfg
                default 
                execing config.cfg
                config 
                execing autoexec.cfg
                autoexec 
                argument 

                """)
        #expect(host.interpreter.variables[.sensitivity] == "5")

        try profile.saveConfiguration(of: host.interpreter)
        #expect(profile.script(named: "config.cfg")?.contains("sensitivity \"5\"") == true)
        let original = try String(contentsOf: gameDirectory.appending(path: "config.cfg"), encoding: .utf8)
        #expect(original == "echo config\nsensitivity 2\n", "The game's own config.cfg is never rewritten")
    }

    @Test("A saved config.cfg reloads to the same bindings and variables")
    func configurationRoundTrip() throws {
        let folder = TemporaryFolder()
        let profile = GameProfile(
            gameDirectory: folder.url.appending(path: "id1"), supportDirectory: folder.url.appending(path: "support"))
        var first = GameHost()
        first.start(scripts: profile)
        first.interpreter.enqueue("bind mouse1 +attack\nbind \";\" \"echo semi\"\nvolume 0.25\n")
        _ = try first.requireFrame(after: 0.02)
        try profile.saveConfiguration(of: first.interpreter)

        var second = GameHost()
        second.start(scripts: profile)
        let reloaded = try second.requireFrame(after: 0.02)
        #expect(reloaded.consoleOutput.contains("execing config.cfg\n"))
        #expect(second.interpreter.archivedConfiguration == first.interpreter.archivedConfiguration)
        #expect(second.interpreter.bindings[.mouse1] == "+attack")
        #expect(second.interpreter.variables[.soundVolume] == "0.25")

        // config.cfg lists only bound keys, and default.cfg runs first, so in WinQuake an unbound default
        // key is bound again on the next start.
        second.interpreter.enqueue("unbind w\n")
        _ = try second.requireFrame(after: 0.02)
        try profile.saveConfiguration(of: second.interpreter)
        var third = GameHost()
        third.start(scripts: profile)
        _ = try third.requireFrame(after: 0.02)
        #expect(third.interpreter.bindings[try #require(Key(name: "w"))] == "+forward")
    }

    @Test("Each game directory gets its own settings folder")
    func separateSettingsPerGame() {
        let support = URL(filePath: "/tmp/support")
        let id1 = GameProfile(gameDirectory: URL(filePath: "/games/id1"), supportDirectory: support)
        let rogue = GameProfile(gameDirectory: URL(filePath: "/games/rogue"), supportDirectory: support)
        #expect(id1.settingsDirectory != rogue.settingsDirectory)
        #expect(id1.settingsDirectory.lastPathComponent == "id1")
        #expect(rogue.settingsDirectory.lastPathComponent == "rogue")
        let upper = GameProfile(gameDirectory: URL(filePath: "/games/ID1"), supportDirectory: support)
        #expect(upper.settingsDirectory == id1.settingsDirectory)
    }

    @Test("Settings and saves in the old hashed folder move into the named one, keeping what is there")
    func movesLegacySettings() throws {
        let folder = TemporaryFolder()
        let original = folder.url.appending(path: "Quake/id1")
        try FileManager.default.createDirectory(at: original, withIntermediateDirectories: true)
        let support = folder.url.appending(path: "support")
        let legacy = GameProfile.legacyFolderName(for: original.resolvingSymlinksInPath().standardizedFileURL)
        try folder.write("old config", to: "support/\(legacy)/config.cfg")
        try folder.write("old save", to: "support/\(legacy)/s0.sav")
        try folder.write("new save", to: "support/id1/s1.sav")
        try folder.write("kept", to: "support/id1/s0.sav")

        let profile = GameProfile(gameDirectory: support.appending(path: "id1"), supportDirectory: support)
        profile.moveLegacySettings(from: original)
        #expect(profile.script(named: "config.cfg") == "old config")
        #expect(try String(contentsOf: support.appending(path: "id1/s0.sav"), encoding: .utf8) == "kept")
        #expect(try String(contentsOf: support.appending(path: "id1/s1.sav"), encoding: .utf8) == "new save")
        #expect(FileManager.default.fileExists(atPath: support.appending(path: "\(legacy)/s0.sav").path))
    }

    @Test("Mouse look is saved as +mlook, and a first start has no saved configuration")
    func savesMouseLook() throws {
        let folder = TemporaryFolder()
        let profile = GameProfile(
            gameDirectory: folder.url.appending(path: "id1"), supportDirectory: folder.url.appending(path: "support"))
        #expect(!profile.hasSavedConfiguration)
        try profile.saveConfiguration(of: GameHost().interpreter, isMouseLooking: true)
        #expect(profile.hasSavedConfiguration)
        #expect(profile.script(named: "config.cfg")?.hasSuffix("+mlook\n") == true)
        try profile.saveConfiguration(of: GameHost().interpreter)
        #expect(profile.script(named: "config.cfg")?.contains("mlook") == false)
    }

    @Test("Paths that could leave the game folder are refused", arguments: ["../outside", "/etc/hosts", "a\\b", ""])
    func unsafePaths(path: String) {
        let profile = GameProfile(gameDirectory: URL(filePath: "/games/id1"), supportDirectory: URL(filePath: "/tmp"))
        #expect(profile.script(named: path) == nil)
    }

    @Test("Built-in scripts keep the host usable without game data")
    func builtInScripts() {
        let folder = TemporaryFolder()
        let profile = GameProfile(gameDirectory: folder.url, supportDirectory: folder.url.appending(path: "support"))
        #expect(profile.script(named: "quake.rc") == GameProfile.startupScript)
        #expect(profile.script(named: "default.cfg")?.contains("bind w +forward") == true)
        #expect(profile.script(named: "autoexec.cfg") == "")
        #expect(profile.script(named: "missing.cfg") == nil)
    }

    @Test("Script text ends at the first NUL byte")
    func stopsAtNul() throws {
        let folder = TemporaryFolder()
        try folder.write("echo kept\n\0echo dropped\n", to: "game/test.cfg")
        let profile = GameProfile(gameDirectory: folder.url.appending(path: "game"), supportDirectory: folder.url)
        #expect(profile.script(named: "test.cfg") == "echo kept\n")
    }
}
