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
///
/// A profile is the host's `ScriptSource`: `exec` asks it for `quake.rc`, `default.cfg`, `config.cfg` and
/// the rest. ``script(named:)`` looks in the settings folder (for `config.cfg` only), then in the game
/// directory or the game's own search path, then falls back to the built-in ``startupScript`` and
/// ``fallbackBindings``, so the host works before any game data is chosen.
///
/// This type has nothing to do with `EngineProfile`, which chooses between the classic and extended engines.
///
/// ```swift
/// let profile = GameProfile(gameDirectory: gameDirectory, supportDirectory: support)
/// host.start(scripts: profile, launchArguments: ["-game", "id1"])
/// // later, when the player quits:
/// try profile.saveConfiguration(of: host.interpreter)
/// ```
public struct GameProfile: ScriptSource {
    /// The text of `quake.rc` used when the game has none: run the defaults, the saved settings and the
    /// autoexec, then the command line's commands.
    public static let startupScript = "exec default.cfg\nexec config.cfg\nexec autoexec.cfg\nstuffcmds\n"

    /// The text of `default.cfg` used when the game has none, which binds W, A, S and D to movement.
    ///
    /// It keeps the host usable before any game data has been chosen. It starts with `unbindall`, as the
    /// retail `default.cfg` does.
    public static let fallbackBindings =
        "unbindall\nbind w +forward\nbind s +back\nbind a +moveleft\nbind d +moveright\n"

    /// The name of the saved settings file, `config.cfg`.
    public static let configurationFileName = "config.cfg"

    /// The game's folder, such as `id1`, with symbolic links resolved.
    ///
    /// It is only ever read.
    public let gameDirectory: URL

    /// The per-game folder in Application Support where `config.cfg` and saved games go.
    public let settingsDirectory: URL

    /// The game's own search path (packs, then loose files).
    ///
    /// Without one, loose files are read directly.
    private let gameFiles: (any ScriptSource)?

    /// Creates a profile for a game folder.
    ///
    /// Symbolic links in `gameDirectory` are resolved first, so the same folder reached by a link gets the same
    /// settings. Nothing is created on disk until ``saveConfiguration(of:isMouseLooking:)`` runs.
    ///
    /// - Parameters:
    ///   - gameDirectory: The game's folder, such as `id1`. Its last path component names the settings folder.
    ///   - supportDirectory: The folder that holds every game's settings folder, usually in Application
    ///     Support.
    ///   - gameFiles: The game's own search path, packs then loose files. When `nil`, scripts are read from
    ///     `gameDirectory` directly.
    public init(gameDirectory: URL, supportDirectory: URL, gameFiles: (any ScriptSource)? = nil) {
        let gameDirectory = gameDirectory.resolvingSymlinksInPath().standardizedFileURL
        self.gameDirectory = gameDirectory
        self.settingsDirectory = supportDirectory.appending(
            path: Self.folderName(for: gameDirectory),
            directoryHint: .isDirectory
        )
        self.gameFiles = gameFiles
    }

    /// Returns the text of a script, looked up the way `exec` needs it.
    ///
    /// The order is the settings folder (for `config.cfg` only), the game directory when there is no
    /// `gameFiles` search path, then that search path, then the built-in text for `quake.rc`, `default.cfg`,
    /// `config.cfg` and `autoexec.cfg`. A name that is absolute, empty, contains a backslash or has a `..`
    /// component finds nothing, and neither does a symbolic link that leads outside its folder.
    ///
    /// - Parameter name: The script's path relative to the game directory, such as `default.cfg`.
    /// - Returns: The script's text, or `nil` if it can't be found.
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
    ///
    /// The settings folder is created if it doesn't exist.
    ///
    /// - Parameters:
    ///   - interpreter: The console whose archived bindings and variables to save.
    ///   - isMouseLooking: Whether `+mlook` is held, so the file ends with it and the game starts the same way.
    /// - Throws: The error from `FileManager` or `Data` when the folder or file can't be written.
    public func saveConfiguration(of interpreter: CommandInterpreter, isMouseLooking: Bool = false) throws {
        try FileManager.default.createDirectory(at: settingsDirectory, withIntermediateDirectories: true)
        let file = settingsDirectory.appending(path: Self.configurationFileName)
        let text = interpreter.archivedConfiguration + (isMouseLooking ? "+mlook\n" : "")
        try Data(text.utf8).write(to: file, options: .atomic)
    }

    /// A Boolean value that indicates whether SwiftQuake has saved a `config.cfg` for this game yet.
    ///
    /// Until it has, the game starts with mouse look.
    public var hasSavedConfiguration: Bool {
        FileManager.default.fileExists(atPath: settingsDirectory.appending(path: Self.configurationFileName).path)
    }

    /// Moves the settings and saves of SwiftQuake 1.3 and earlier, kept in a folder named from a hash of the
    /// game folder's path, into this game's named folder.
    ///
    /// Nothing already there is replaced.
    ///
    /// The old folder is removed when only a `.DS_Store` file is left in it. Errors are ignored, so a move
    /// that fails leaves the files where they were.
    ///
    /// - Parameter originalGameDirectory: The game folder as the old version knew it; its path gives the
    ///   old folder's name.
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

    /// Returns the folders to read a script from, in order.
    ///
    /// - Parameter name: The script's name; only `config.cfg` is looked for in the settings folder.
    /// - Returns: The settings folder (for `config.cfg`), then the game directory unless `gameFiles` is set.
    private func searchDirectories(for name: String) -> [URL] {
        var directories: [URL] = []
        if name == Self.configurationFileName { directories.append(settingsDirectory) }
        if gameFiles == nil { directories.append(gameDirectory) }
        return directories
    }

    /// Reads a script from a folder, refusing a symbolic link that leads outside it.
    ///
    /// - Parameters:
    ///   - name: The script's path relative to `directory`.
    ///   - directory: The folder to read from.
    /// - Returns: The script's text, or `nil` if the file can't be read or isn't inside `directory`.
    private static func readScript(named name: String, in directory: URL) -> String? {
        let file = directory.appending(path: name).resolvingSymlinksInPath().standardizedFileURL
        // A symbolic link must not lead outside the directory it was found in.
        guard file.path.hasPrefix(directory.path + "/"), let data = try? Data(contentsOf: file) else { return nil }
        return scriptText(from: data)
    }

    /// Returns the built-in text for a script that has no file.
    ///
    /// - Parameter name: The script's name.
    /// - Returns: ``startupScript`` for `quake.rc`, ``fallbackBindings`` for `default.cfg`, an empty string
    ///   for `config.cfg` and `autoexec.cfg`; otherwise, `nil`.
    private static func builtInScript(named name: String) -> String? {
        switch name {
        case "quake.rc": startupScript
        case "default.cfg": fallbackBindings
        case configurationFileName, "autoexec.cfg": ""
        default: nil
        }
    }

    /// Returns the text of a script file, up to the first NUL byte.
    ///
    /// Quake reads scripts as C strings, so a NUL byte ends the text.
    ///
    /// - Parameter data: The bytes of a script file.
    /// - Returns: The bytes before the first zero byte, decoded as UTF-8.
    static func scriptText(from data: Data) -> String {
        String(decoding: data.prefix { $0 != 0 }, as: UTF8.self)
    }

    /// Returns `true` if `path` stays inside the folder it is relative to; otherwise, `false`.
    ///
    /// A path is unsafe when it is empty, starts with `/`, contains a backslash or has a `..` component.
    ///
    /// - Parameter path: The script name to check.
    /// - Returns: Whether the path is safe to read.
    static func isSafeRelativePath(_ path: String) -> Bool {
        !path.isEmpty
            && !path.hasPrefix("/")
            && !path.contains("\\")
            && !path.split(separator: "/").contains("..")
    }

    /// Returns the name of a game directory's own settings folder.
    ///
    /// Each game directory gets its own folder, named after it in lower case: `id1`, `hipnotic`, `rogue`.
    ///
    /// - Parameter gameDirectory: The game's folder.
    /// - Returns: The folder's last path component in lower case.
    static func folderName(for gameDirectory: URL) -> String {
        gameDirectory.lastPathComponent.lowercased()
    }

    /// Returns the name that SwiftQuake 1.3 and earlier gave the settings folder, from a hash of the game
    /// folder's path.
    ///
    /// - Parameter gameDirectory: The game's folder.
    /// - Returns: The first 12 bytes of the SHA-256 of the folder's path, as 24 lower-case hexadecimal digits.
    static func legacyFolderName(for gameDirectory: URL) -> String {
        SHA256.hash(data: Data(gameDirectory.path.utf8))
            .prefix(12)
            .map { byte in String(byte, radix: 16).leftPadded(to: 2) }
            .joined()
    }
}

extension String {
    /// Returns the string with `padding` added at the start until it is `width` characters long.
    ///
    /// - Parameters:
    ///   - width: The length to reach. A string that is already as long is returned as it is.
    ///   - padding: The character to add.
    /// - Returns: The padded string.
    fileprivate func leftPadded(to width: Int, with padding: Character = "0") -> String {
        String(repeating: padding, count: max(0, width - count)) + self
    }
}
