// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Observation
import QuakeAssets

/// Tracks the player's chosen game data folder and whether its packs can be mounted.
///
/// The folder is only ever read. Until the data picker lands (Phase 8), the folder comes
/// from the `SWIFTQUAKE_DATA` environment variable.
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

    init(environment: [String: String] = [:]) {
        if let configured = environment[Self.environmentKey], !configured.isEmpty {
            choose(URL(filePath: configured, directoryHint: .isDirectory))
        }
    }

    /// Mounts the folder's packs and records the outcome.
    func choose(_ folder: URL) {
        do {
            let fileSystem = try GameFileSystem(directory: folder)
            // Loose files alone are legal for the engine, but not enough to start a game.
            guard !fileSystem.packs.isEmpty else {
                status = .unusable(folder: folder, reason: "no pak0.pak was found in it or in its id1 folder")
                return
            }
            status = .found(folder: fileSystem.directory, packNames: fileSystem.packNames)
        } catch {
            status = .unusable(folder: folder, reason: String(describing: error))
        }
    }
}
