// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Observation
import QuakeAssets

/// Tracks the player's chosen game data folder, whether its packs can be mounted, and which games it holds, and
/// copies it into SwiftQuake's own folder in Application Support, where the game then runs from.
///
/// The chosen folder is only ever read. It comes from the launcher's folder picker, remembered between launches,
/// or from the `SWIFTQUAKE_DATA` environment variable, which wins when set. When it is gone (a drive unplugged,
/// say), the copy is used on its own.
@MainActor
@Observable
final class GameDataLibrary {
    enum Status: Equatable {
        case notChosen
        case found(folder: URL, packNames: [String])
        case unusable(folder: URL, reason: String)
    }

    /// Copying the chosen folder into the library.
    enum CopyState: Equatable {
        case idle
        case copying(copied: Int64, total: Int64)
        case done
        case failed(String)
    }

    static let environmentKey = "SWIFTQUAKE_DATA"

    /// `~/Library/Application Support/SwiftQuake`: a copy of each game folder, named as it is (`id1`, `hipnotic`,
    /// `rogue`, …), with that game's `config.cfg` and saves beside its files.
    static var defaultLibraryFolder: URL {
        URL.applicationSupportDirectory.appending(path: "SwiftQuake", directoryHint: .isDirectory)
    }

    private(set) var status: Status = .notChosen
    /// `id1` and the mission packs or mods beside it: the `-game` folders the launcher offers.
    private(set) var games: [String] = []
    private(set) var copyState = CopyState.idle
    let libraryFolder: URL

    init(environment: [String: String] = [:], remembered: URL? = nil, libraryFolder: URL? = nil) {
        self.libraryFolder = libraryFolder ?? Self.defaultLibraryFolder
        if let configured = environment[Self.environmentKey], !configured.isEmpty {
            choose(URL(filePath: configured, directoryHint: .isDirectory))
        } else if let remembered {
            choose(remembered)
            // The original is gone, but an earlier copy can still be played.
            if case .unusable = status, Self.holdsGame(self.libraryFolder) { choose(self.libraryFolder) }
        }
    }

    /// The folder the game runs from: the library once the copy is complete, else the chosen folder.
    var playFolder: URL? {
        guard folder != nil else { return nil }
        return copyState == .done ? libraryFolder : folder
    }

    /// Copies whatever the library lacks from the chosen folder, off the main thread. Files already copied are
    /// kept, so this is quick after the first time.
    func copyIntoLibrary() {
        guard let folder else { return }
        if case .copying = copyState { return }
        let library = libraryFolder
        copyState = .copying(copied: 0, total: 0)
        Task.detached(priority: .userInitiated) {
            do {
                let copy = try GameFolderCopy(from: folder, into: library)
                let total = copy.totalBytes
                await MainActor.run { self.copyState = .copying(copied: 0, total: total) }
                try copy.perform { copied in
                    Task { @MainActor in
                        if case .copying = self.copyState { self.copyState = .copying(copied: copied, total: total) }
                    }
                }
                await MainActor.run { self.copyState = .done }
            } catch {
                let reason = (error as? CocoaError)?.localizedDescription ?? String(describing: error)
                await MainActor.run { self.copyState = .failed(reason) }
            }
        }
    }

    private static func holdsGame(_ folder: URL) -> Bool {
        (try? GameFileSystem(directory: folder))?.packs.isEmpty == false
    }

    var folder: URL? {
        if case .found(let folder, _) = status { folder } else { nil }
    }

    /// Mounts the folder's packs and records the outcome.
    func choose(_ folder: URL) {
        copyState = .idle
        do {
            let fileSystem = try GameFileSystem(directory: folder)
            // Loose files alone are legal for the engine, but not enough to start a game.
            guard !fileSystem.packs.isEmpty else {
                status = .unusable(folder: folder, reason: "no pak0.pak was found in it or in its id1 folder")
                games = []
                return
            }
            status = .found(folder: fileSystem.directory, packNames: fileSystem.packNames)
            games = GameFileSystem.games(in: fileSystem.directory)
        } catch {
            status = .unusable(folder: folder, reason: String(describing: error))
            games = []
        }
    }

    /// The name the launcher shows for a game folder.
    static func title(of game: String) -> String {
        switch game {
        case "id1": "Quake"
        case "hipnotic": "Mission Pack 1 (hipnotic)"
        case "rogue": "Mission Pack 2 (rogue)"
        default: game
        }
    }
}
