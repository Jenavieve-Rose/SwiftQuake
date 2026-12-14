// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Observation
import QuakeMetalRenderer

/// The launcher's choices, remembered between launches: the data folder, the game, the renderer and full
/// screen.
///
/// Bindings and volumes are kept by the game itself, in each game's `config.cfg`.
///
/// The launcher's controls bind to these properties. Each property writes its new value to `UserDefaults` as
/// soon as it changes, and ``init(defaults:)`` reads them back, so the choices survive a restart. The class is
/// observable, so SwiftUI redraws when a property changes. ``LaunchView`` turns the values into a
/// ``LaunchChoice`` when the player presses Play.
///
/// ```swift
/// let settings = LaunchSettings()
/// settings.renderer = .metal  // saved to UserDefaults at once
/// ```
@MainActor
@Observable
final class LaunchSettings {
    /// The `UserDefaults` keys the settings are stored under.
    ///
    /// Each property of ``LaunchSettings`` has one key, used both when it is saved and when ``init(defaults:)``
    /// reads it back. Changing a key name would forget the player's earlier choices.
    private enum Keys {
        /// The key for the data folder's path.
        static let folder = "dataFolder"

        /// The key for the game's folder name.
        static let game = "game"

        /// The key for the renderer's raw value.
        static let renderer = "renderer"

        /// The key for the full-screen flag.
        static let fullScreen = "fullScreen"
    }

    /// The store the settings are saved to and read from.
    private let defaults: UserDefaults

    /// The folder the player chose as holding their copy of the game, or `nil` when none has been chosen.
    ///
    /// Stored as a path; setting it to `nil` stores `nil`.
    var folder: URL? {
        didSet { defaults.set(folder?.path, forKey: Keys.folder) }
    }

    /// The name of the game folder to play: `id1` for Quake, or a mission pack or mod folder beside it.
    var game: String {
        didSet { defaults.set(game, forKey: Keys.game) }
    }

    /// The renderer to play with, saved as its raw value.
    var renderer: GameDisplay.Backend {
        didSet { defaults.set(renderer.rawValue, forKey: Keys.renderer) }
    }

    /// A Boolean value that indicates whether the game window opens in full screen.
    var startsFullScreen: Bool {
        didSet { defaults.set(startsFullScreen, forKey: Keys.fullScreen) }
    }

    /// Creates settings holding the values saved in `defaults`.
    ///
    /// Missing values take defaults: no folder, the game `id1`, the software renderer, and windowed. An
    /// empty or unreadable renderer name also gives the software renderer. Loading doesn't write anything
    /// back, because the `didSet` observers don't run inside an initializer.
    ///
    /// - Parameter defaults: The store to read from and save to.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // An empty path is no choice at all, so the launcher asks for the folder.
        folder = defaults.string(forKey: Keys.folder).flatMap {
            $0.isEmpty ? nil : URL(filePath: $0, directoryHint: .isDirectory)
        }
        game = defaults.string(forKey: Keys.game) ?? "id1"
        renderer = defaults.string(forKey: Keys.renderer).flatMap(GameDisplay.Backend.init(rawValue:)) ?? .software
        startsFullScreen = defaults.bool(forKey: Keys.fullScreen)
    }
}

/// What the launcher hands the game window.
///
/// ``LaunchView`` makes one when the player presses Play, from the ``LaunchSettings`` and the
/// ``GameDataLibrary``. It is `Codable` and `Hashable` because SwiftUI uses it as the value of the game's
/// `WindowGroup`; ``GameWindowView`` and ``GameController`` read it to start the game.
///
/// ```swift
/// let choice = LaunchChoice(
///     folder: folder, game: "id1", renderer: GameDisplay.Backend.metal.rawValue,
///     startsFullScreen: false)
/// ```
///
/// When the console's `game` command switches mod, the window copies its choice, changes ``game`` and starts
/// again from the copy.
struct LaunchChoice: Hashable, Codable {
    /// The player's game data folder, as ``GameDataLibrary/folder`` gives it; the game only reads it.
    var folder: URL

    /// The name of the game folder to play: `id1`, or a mission pack or mod folder beside it.
    ///
    /// After the `game` command it can also be several mod folders joined by `;`, the last searched first, such
    /// as `quoth;mymod`.
    var game: String

    /// The raw value of the chosen ``GameDisplay/Backend``.
    var renderer: String

    /// A Boolean value that indicates whether the window opens in full screen.
    var startsFullScreen: Bool
}
