// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Observation
import QuakeAssets

/// Tracks the player's chosen game data folder, whether its packs can be mounted, and which games it holds.
///
/// The folder is only ever read. It comes from the launcher's folder picker, remembered between launches,
/// or from the `SWIFTQUAKE_DATA` environment variable, which wins when set.
@MainActor
@Observable
final class GameDataLibrary {
    enum Status: Equatable {
        case notChosen
        case found(folder: URL, packNames: [String])
        case unusable(folder: URL, reason: String)
    }

    static let environmentKey = "SWIFTQUAKE_DATA"

    private(set) var status: Status = .notChosen
    /// `id1` and the mission packs or mods beside it: the `-game` folders the launcher offers.
    private(set) var games: [String] = []

    init(environment: [String: String] = [:], remembered: URL? = nil) {
        if let configured = environment[Self.environmentKey], !configured.isEmpty {
            choose(URL(filePath: configured, directoryHint: .isDirectory))
        } else if let remembered {
            choose(remembered)
        }
    }

    var folder: URL? {
        if case .found(let folder, _) = status { folder } else { nil }
    }

    /// Mounts the folder's packs and records the outcome.
    func choose(_ folder: URL) {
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
        default: game.split(separator: ";").last.map(String.init) ?? game
        }
    }
}
