// SPDX-License-Identifier: GPL-2.0-or-later
import CryptoKit
import Foundation
import QuakeCommands
import QuakeFoundation

/// Where a game's scripts come from and where its settings are saved.
///
/// The game directory is treated as read-only. `config.cfg` is saved to a per-game folder in
/// Application Support, named after the game folder, and read back from there first, so the retail files are
/// never modified.
public struct GameProfile: ScriptSource {
    public static let startupScript = "exec default.cfg\nexec config.cfg\nexec autoexec.cfg\nstuffcmds\n"
    /// Keeps the host usable before any game data has been chosen.
    /// Starts with `unbindall`, as the retail `default.cfg` does.
    public static let fallbackBindings =
        "unbindall\nbind w +forward\nbind s +back\nbind a +moveleft\nbind d +moveright\n"
    public static let configurationFileName = "config.cfg"

    public let gameDirectory: URL
    public let settingsDirectory: URL
    /// The game's own search path (packs, then loose files). Without one, loose files are read directly.
    private let gameFiles: (any ScriptSource)?

    public init(gameDirectory: URL, supportDirectory: URL, gameFiles: (any ScriptSource)? = nil) {
        let gameDirectory = gameDirectory.resolvingSymlinksInPath().standardizedFileURL
        self.gameDirectory = gameDirectory
        self.settingsDirectory = supportDirectory.appending(
            path: Self.folderName(for: gameDirectory),
            directoryHint: .isDirectory
        )
        self.gameFiles = gameFiles
    }

    public func script(named name: String) -> String? {
        guard Self.isSafeRelativePath(name) else { return nil }
        for directory in searchDirectories(for: name) {
            if let text = Self.readScript(named: name, in: directory) { return text }
        }
        if let text = gameFiles?.script(named: name) { return text }
        return Self.builtInScript(named: name)
    }

    /// Writes the interpreter's archived bindings and variables to `config.cfg` atomically, then `+mlook` while
    /// mouse look is on, as Host_WriteConfiguration (host.c) does.
    public func saveConfiguration(of interpreter: CommandInterpreter, isMouseLooking: Bool = false) throws {
        try FileManager.default.createDirectory(at: settingsDirectory, withIntermediateDirectories: true)
        let file = settingsDirectory.appending(path: Self.configurationFileName)
        let text = interpreter.archivedConfiguration + (isMouseLooking ? "+mlook\n" : "")
        try Data(text.utf8).write(to: file, options: .atomic)
    }

    /// Whether SwiftQuake has saved a `config.cfg` for this game yet. Until it has, the game starts with mouse look.
    public var hasSavedConfiguration: Bool {
        FileManager.default.fileExists(atPath: settingsDirectory.appending(path: Self.configurationFileName).path)
    }

    /// Moves the settings and saves of SwiftQuake 1.3 and earlier, kept in a folder named from a hash of the game
    /// folder's path, into this game's named folder. Nothing already there is replaced.
    public func moveLegacySettings(from originalGameDirectory: URL) {
        let original = originalGameDirectory.resolvingSymlinksInPath().standardizedFileURL
        let legacy = settingsDirectory.deletingLastPathComponent().appending(
            path: Self.legacyFolderName(for: original), directoryHint: .isDirectory)
        let manager = FileManager.default
        guard legacy != settingsDirectory, let items = try? manager.contentsOfDirectory(atPath: legacy.path) else {
            return
        }
        try? manager.createDirectory(at: settingsDirectory, withIntermediateDirectories: true)
        for item in items where !manager.fileExists(atPath: settingsDirectory.appending(path: item).path) {
            try? manager.moveItem(at: legacy.appending(path: item), to: settingsDirectory.appending(path: item))
        }
        if (try? manager.contentsOfDirectory(atPath: legacy.path))?.allSatisfy({ $0 == ".DS_Store" }) == true {
            try? manager.removeItem(at: legacy)
        }
    }

    // MARK: Lookup

    private func searchDirectories(for name: String) -> [URL] {
        var directories: [URL] = []
        if name == Self.configurationFileName { directories.append(settingsDirectory) }
        if gameFiles == nil { directories.append(gameDirectory) }
        return directories
    }

    private static func readScript(named name: String, in directory: URL) -> String? {
        let file = directory.appending(path: name).resolvingSymlinksInPath().standardizedFileURL
        // A symbolic link must not lead outside the directory it was found in.
        guard file.path.hasPrefix(directory.path + "/"), let data = try? Data(contentsOf: file) else { return nil }
        return scriptText(from: data)
    }

    private static func builtInScript(named name: String) -> String? {
        switch name {
        case "quake.rc": startupScript
        case "default.cfg": fallbackBindings
        case configurationFileName, "autoexec.cfg": ""
        default: nil
        }
    }

    /// Quake reads scripts as C strings, so text ends at the first NUL byte.
    static func scriptText(from data: Data) -> String {
        String(decoding: data.prefix { $0 != 0 }, as: UTF8.self)
    }

    static func isSafeRelativePath(_ path: String) -> Bool {
        !path.isEmpty
            && !path.hasPrefix("/")
            && !path.contains("\\")
            && !path.split(separator: "/").contains("..")
    }

    /// Each game directory gets its own settings folder, named after it in lower case: `id1`, `hipnotic`, `rogue`.
    static func folderName(for gameDirectory: URL) -> String {
        gameDirectory.lastPathComponent.lowercased()
    }

    /// SwiftQuake 1.3 and earlier named the settings folder from a hash of the game folder's path.
    static func legacyFolderName(for gameDirectory: URL) -> String {
        SHA256.hash(data: Data(gameDirectory.path.utf8))
            .prefix(12)
            .map { byte in String(byte, radix: 16).leftPadded(to: 2) }
            .joined()
    }
}

extension String {
    fileprivate func leftPadded(to width: Int, with padding: Character = "0") -> String {
        String(repeating: padding, count: max(0, width - count)) + self
    }
}
