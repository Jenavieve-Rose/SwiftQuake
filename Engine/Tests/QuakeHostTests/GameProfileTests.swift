// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeCommands
import QuakeFoundation
import QuakeHost
import Testing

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
        host.start(scripts: profile, launchCommands: "echo argument\nsensitivity 5\n")
        let startupFrame = try host.requireFrame(after: 0.02)
        #expect(startupFrame.consoleOutput == ["default", "config", "autoexec", "argument"])
        #expect(host.interpreter.variables[.sensitivity] == "5")

        try profile.saveConfiguration(of: host.interpreter)
        #expect(profile.script(named: "config.cfg")?.contains("sensitivity \"5\"") == true)
        let original = try String(contentsOf: gameDirectory.appending(path: "config.cfg"), encoding: .utf8)
        #expect(original == "echo config\nsensitivity 2\n", "The game's own config.cfg is never rewritten")
    }

    @Test("Each game directory gets its own settings folder")
    func separateSettingsPerGame() {
        let support = URL(filePath: "/tmp/support")
        let id1 = GameProfile(gameDirectory: URL(filePath: "/games/id1"), supportDirectory: support)
        let rogue = GameProfile(gameDirectory: URL(filePath: "/games/rogue"), supportDirectory: support)
        #expect(id1.settingsDirectory != rogue.settingsDirectory)
        #expect(id1.settingsDirectory.lastPathComponent.count == 24)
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
