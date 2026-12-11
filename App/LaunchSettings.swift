// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Observation
import QuakeMetalRenderer

/// The launcher's choices, remembered between launches: the data folder, the game, the renderer and full screen.
/// Bindings and volumes are kept by the game itself, in each game's `config.cfg`.
@MainActor
@Observable
final class LaunchSettings {
    private enum Keys {
        static let folder = "dataFolder"
        static let game = "game"
        static let renderer = "renderer"
        static let fullScreen = "fullScreen"
    }

    private let defaults: UserDefaults

    var folder: URL? {
        didSet { defaults.set(folder?.path, forKey: Keys.folder) }
    }
    var game: String {
        didSet { defaults.set(game, forKey: Keys.game) }
    }
    var renderer: GameDisplay.Backend {
        didSet { defaults.set(renderer.rawValue, forKey: Keys.renderer) }
    }
    var startsFullScreen: Bool {
        didSet { defaults.set(startsFullScreen, forKey: Keys.fullScreen) }
    }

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
struct LaunchChoice: Hashable, Codable {
    /// Where the game runs from: SwiftQuake's library in Application Support, or the chosen folder if the copy
    /// could not be made.
    var folder: URL
    var game: String
    var renderer: String
    var startsFullScreen: Bool
    /// The folder the player chose, when the game runs from the library: its 1.3 settings folder is moved across.
    var originalFolder: URL? = nil
}
