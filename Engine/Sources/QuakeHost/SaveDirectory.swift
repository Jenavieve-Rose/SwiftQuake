// SPDX-License-Identifier: GPL-2.0-or-later
// Names follow id Software's WinQuake common.c (COM_DefaultExtension) and host_cmd.c, which keep
// saves in `com_gamedir`.
import Foundation
import QuakeFoundation

/// Where saved games live, and how to read and write them.
///
/// New saves go to the game's settings folder in Application Support, written atomically. Saves already in
/// the game folder, which is read-only, are found there and imported when they are loaded. A save's name
/// is the name the player types after `save` or `load`; ``fileName(for:)`` adds the `.sav` extension.
///
/// ```swift
/// let saves = SaveDirectory(profile: profile)
/// try saves.write(bytes, as: "s0")
/// let titles = saves.slotTitles()
/// ```
public struct SaveDirectory: Sendable {
    /// The folder new saves are written to, and where reads look first.
    public let directory: URL

    /// The game folder, read but never written, or `nil` when saves are only looked for in ``directory``.
    public let importDirectory: URL?

    /// Creates a save location from a writable folder and an optional read-only one.
    ///
    /// - Parameters:
    ///   - directory: The folder new saves are written to.
    ///   - importDirectory: The folder to read saves from when ``directory`` doesn't have them.
    public init(directory: URL, importDirectory: URL? = nil) {
        self.directory = directory
        self.importDirectory = importDirectory
    }

    /// Creates the save location of a game profile.
    ///
    /// Saves are written to the profile's settings folder and read from its game folder as well.
    ///
    /// - Parameter profile: The profile that names the settings folder and the game folder.
    public init(profile: GameProfile) {
        self.init(directory: profile.settingsDirectory, importDirectory: profile.gameDirectory)
    }

    /// Returns the file name a save is stored under.
    ///
    /// This is `COM_DefaultExtension (name, ".sav")`: the extension is added unless the last part of the
    /// name already has a dot.
    ///
    /// ```swift
    /// SaveDirectory.fileName(for: "s0")      // "s0.sav"
    /// SaveDirectory.fileName(for: "s0.sav")  // "s0.sav"
    /// ```
    ///
    /// - Parameter name: The name the player gave, possibly with folders in it.
    /// - Returns: `name`, with `.sav` appended when its last path component has no dot.
    public static func fileName(for name: String) -> String {
        let last = name.split(separator: "/", omittingEmptySubsequences: false).last ?? ""
        return last.contains(".") ? name : name + ".sav"
    }

    /// Returns `true` if `name` may be used as a save name; otherwise, `false`.
    ///
    /// `Host_Savegame_f` refuses `..` anywhere in the name; absolute names and empty names are refused here
    /// too.
    ///
    /// - Parameter name: The name the player gave.
    /// - Returns: `true` when the name has no `..`, doesn't start with `/` and isn't empty.
    public static func isAllowed(_ name: String) -> Bool {
        !name.contains("..") && !name.hasPrefix("/") && !name.isEmpty
    }

    /// Returns the path printed in "Saving game to …".
    ///
    /// - Parameter name: The save's name.
    /// - Returns: The full path of the file in ``directory``.
    public func displayPath(for name: String) -> String {
        directory.appending(path: Self.fileName(for: name)).path
    }

    /// Returns the save's bytes, or `nil` if neither folder has it.
    ///
    /// The settings folder is tried first, then the game folder.
    ///
    /// - Parameter name: The save's name, as ``fileName(for:)`` takes it.
    /// - Returns: The file's contents, or `nil` when it can't be read from either folder.
    public func read(_ name: String) -> [UInt8]? {
        let fileName = Self.fileName(for: name)
        for folder in [directory] + (importDirectory.map { [$0] } ?? []) {
            let file = folder.appending(path: fileName)
            if let data = try? Data(contentsOf: file) { return Array(data) }
        }
        return nil
    }

    /// Writes a save to ``directory``.
    ///
    /// The whole save goes to a temporary file that is then moved into place, so a crash never leaves half
    /// a save. Missing folders are created first.
    ///
    /// - Parameters:
    ///   - bytes: The save file's contents.
    ///   - name: The save's name, as ``fileName(for:)`` takes it.
    /// - Throws: The Foundation error when the folder can't be created or the file can't be written.
    public func write(_ bytes: [UInt8], as name: String) throws {
        let file = directory.appending(path: Self.fileName(for: name))
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(bytes).write(to: file, options: .atomic)
    }

    /// Returns the title of each save the load menu lists, `s0` to `s11`.
    ///
    /// This follows `M_ScanSaves`. A slot whose save is missing or whose header can't be read has no title.
    ///
    /// - Parameter count: How many slots to scan, named `s0` upward.
    /// - Returns: One entry for each slot: the save's title, or `nil` for an unused slot.
    public func slotTitles(count: Int = 12) -> [String?] {
        (0..<count).map { slot in
            guard let bytes = read("s\(slot)"), let saved = try? SavedGameHeader(bytes: bytes) else { return nil }
            return saved.title
        }
    }
}

/// The version and comment lines at the start of a save file, which the load menu reads.
///
/// A save file is text. Its first line is the save version, and its second line is the comment that
/// `Host_Savegame_f` wrote: the level's title and the time, with spaces turned into underscores.
///
/// ```swift
/// if let bytes = saves.read("s0"), let header = try? SavedGameHeader(bytes: bytes) {
///     print(header.title)
/// }
/// ```
public struct SavedGameHeader: Sendable {
    /// The save version from the file's first line.
    public let version: Int

    /// The comment line's first 39 bytes, with underscores shown as spaces.
    public let title: String

    /// Creates a header from the start of a save file.
    ///
    /// - Parameter bytes: The save file's contents.
    /// - Throws: `CocoaError(.fileReadCorruptFile)` when the file has fewer than two lines or its first
    ///   line isn't a number.
    public init(bytes: [UInt8]) throws {
        let lines = bytes.split(separator: UInt8(ascii: "\n"), maxSplits: 2, omittingEmptySubsequences: false)
        guard lines.count >= 2,
            let version = Int(String(decoding: lines[0], as: UTF8.self).trimmingCharacters(in: .whitespaces))
        else { throw CocoaError(.fileReadCorruptFile) }
        self.version = version
        let comment = lines[1].prefix(39).map { $0 == UInt8(ascii: "_") ? UInt8(ascii: " ") : $0 }
        title = NetworkMessage.text(from: comment)
    }
}
