// SPDX-License-Identifier: GPL-2.0-or-later
// Names follow id Software's WinQuake common.c (COM_DefaultExtension) and host_cmd.c, which keep
// saves in `com_gamedir`.
import Foundation
import QuakeFoundation

/// Where saved games live: new saves go to the game's settings folder in Application Support, written
/// atomically; saves already in the read-only game folder are found there and imported when loaded.
public struct SaveDirectory: Sendable {
    public let directory: URL
    /// The game folder, read but never written.
    public let importDirectory: URL?

    public init(directory: URL, importDirectory: URL? = nil) {
        self.directory = directory
        self.importDirectory = importDirectory
    }

    public init(profile: GameProfile) {
        self.init(directory: profile.settingsDirectory, importDirectory: profile.gameDirectory)
    }

    /// `COM_DefaultExtension (name, ".sav")`: the extension is added unless the last part has a dot.
    public static func fileName(for name: String) -> String {
        let last = name.split(separator: "/", omittingEmptySubsequences: false).last ?? ""
        return last.contains(".") ? name : name + ".sav"
    }

    /// Host_Savegame_f refuses `..` anywhere in the name; absolute names are refused here too.
    public static func isAllowed(_ name: String) -> Bool {
        !name.contains("..") && !name.hasPrefix("/") && !name.isEmpty
    }

    /// The path printed in "Saving game to …".
    public func displayPath(for name: String) -> String {
        directory.appending(path: Self.fileName(for: name)).path
    }

    /// The save's bytes: the settings folder first, then the game folder. `nil` when neither has it.
    public func read(_ name: String) -> [UInt8]? {
        let fileName = Self.fileName(for: name)
        for folder in [directory] + (importDirectory.map { [$0] } ?? []) {
            let file = folder.appending(path: fileName)
            if let data = try? Data(contentsOf: file) { return Array(data) }
        }
        return nil
    }

    /// Writes the whole save to a temporary file and moves it into place, so a crash never leaves half a save.
    public func write(_ bytes: [UInt8], as name: String) throws {
        let file = directory.appending(path: Self.fileName(for: name))
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(bytes).write(to: file, options: .atomic)
    }

    /// The saves the load menu lists, `s0` to `s11`: the title of each, or `nil` for an unused slot
    /// (M_ScanSaves).
    public func slotTitles(count: Int = 12) -> [String?] {
        (0..<count).map { slot in
            guard let bytes = read("s\(slot)"), let saved = try? SavedGameHeader(bytes: bytes) else { return nil }
            return saved.title
        }
    }
}

/// The version and comment lines that the load menu reads.
public struct SavedGameHeader: Sendable {
    public let version: Int
    public let title: String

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
