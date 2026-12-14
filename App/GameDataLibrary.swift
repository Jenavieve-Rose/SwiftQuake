// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Observation
import QuakeAssets

/// Tracks the player's chosen game data folder, whether its packs can be mounted, and which games it holds.
///
/// The folder is only ever read. It comes from the launcher's folder picker, remembered between launches,
/// or from the `SWIFTQUAKE_DATA` environment variable, which wins when set.
///
/// The launcher reads the observable ``status`` and ``games`` to draw its form. ``choose(_:)`` checks a folder
/// and sets both, and ``folder`` is where the game runs from once the player presses Play.
///
/// ```swift
/// let library = GameDataLibrary(environment: ProcessInfo.processInfo.environment, remembered: settings.folder)
/// library.choose(folder)
/// if library.games.contains("hipnotic") { settings.game = "hipnotic" }
/// ```
@MainActor
@Observable
final class GameDataLibrary {
    /// Whether a game data folder has been chosen and can be used.
    ///
    /// ``choose(_:)`` sets it. The launcher switches over it to show the folder, its packs, or the reason
    /// the folder was rejected.
    ///
    /// ```swift
    /// if case .found(let folder, let packNames) = library.status {
    ///     print(folder.path, packNames)
    /// }
    /// ```
    enum Status: Equatable {
        /// No folder has been chosen yet.
        case notChosen

        /// The folder holds at least one pack file and can be mounted.
        ///
        /// - `folder`: The game folder the file system mounted, as `GameFileSystem` reports it.
        /// - `packNames`: The names of the packs that were found.
        case found(folder: URL, packNames: [String])

        /// The folder can't be used.
        ///
        /// - `folder`: The folder that was chosen.
        /// - `reason`: A sentence fragment that says why, to show the player.
        case unusable(folder: URL, reason: String)
    }

    /// The name of the environment variable that gives a game data folder, which wins over the remembered one.
    static let environmentKey = "SWIFTQUAKE_DATA"

    /// Whether the chosen folder can be used, and what was found in it.
    private(set) var status: Status = .notChosen

    /// `id1` and the mission packs or mods beside it: the `-game` folders the launcher offers.
    private(set) var games: [String] = []

    /// Creates a library and chooses a folder if the environment or the remembered choice gives one.
    ///
    /// The environment variable wins over `remembered`, even when its folder turns out to be unusable. With
    /// neither, ``status`` stays ``Status/notChosen``.
    ///
    /// ```swift
    /// let library = GameDataLibrary(environment: ["SWIFTQUAKE_DATA": "/Games/Quake"])
    /// ```
    ///
    /// - Parameters:
    ///   - environment: The process environment, searched for `SWIFTQUAKE_DATA`. An empty value counts as unset.
    ///   - remembered: The folder the player chose in an earlier launch, or `nil`.
    init(environment: [String: String] = [:], remembered: URL? = nil) {
        if let configured = environment[Self.environmentKey], !configured.isEmpty {
            choose(URL(filePath: configured, directoryHint: .isDirectory))
        } else if let remembered {
            choose(remembered)
        }
    }

    /// The mounted game folder, or `nil` unless ``status`` is ``Status/found(folder:packNames:)``.
    ///
    /// The launcher passes it to the game as ``LaunchChoice/folder``.
    var folder: URL? {
        if case .found(let folder, _) = status { folder } else { nil }
    }

    /// Mounts the folder's packs and records the outcome.
    ///
    /// The result is in ``status``, and ``games`` lists the game folders found, or is empty when the folder is
    /// unusable. A folder without a pack is unusable, because loose files alone aren't enough to start a game.
    ///
    /// - Parameter folder: The folder to use, which holds `pak0.pak` or has an `id1` folder that does.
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

    /// Returns the name the launcher and the game window show for a game.
    ///
    /// The `game` command can stack several mod folders, joined by `;`. The last one is searched first and is
    /// the mod being played, so it names the whole stack.
    ///
    /// ```swift
    /// GameDataLibrary.title(of: "hipnotic")  // "Mission Pack 1 (hipnotic)"
    /// GameDataLibrary.title(of: "mymod")  // "mymod"
    /// GameDataLibrary.title(of: "quoth;mymod")  // "mymod"
    /// ```
    ///
    /// - Parameter game: The game folder's name, such as `id1`, or several names joined by `;`.
    /// - Returns: A readable title for `id1`, `hipnotic` and `rogue` on their own; otherwise, the last folder's
    ///   name.
    static func title(of game: String) -> String {
        switch game {
        case "id1": "Quake"
        case "hipnotic": "Mission Pack 1 (hipnotic)"
        case "rogue": "Mission Pack 2 (rogue)"
        default: game.split(separator: ";").last.map(String.init) ?? game
        }
    }
}
