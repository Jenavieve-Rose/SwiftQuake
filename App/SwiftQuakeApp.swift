// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI

/// The SwiftQuake application: a launcher that picks the data, the game and the renderer, then the game window.
///
/// The app has two scenes. The launcher window shows ``LaunchView`` over the remembered ``LaunchSettings`` and
/// the ``GameDataLibrary``. Pressing Play opens a game window, a `WindowGroup` keyed by ``LaunchChoice``,
/// that shows ``GameWindowView``, and closes the launcher. Game windows aren't restored at the next launch.
@main
struct SwiftQuakeApp: App {
    /// The launcher's remembered choices, shared by the launcher window.
    @State private var settings: LaunchSettings

    /// The player's game data, found from `SWIFTQUAKE_DATA` or the remembered folder when the app starts.
    @State private var library: GameDataLibrary

    /// Creates the app's state: the settings, then the library that starts from the settings' folder.
    init() {
        let settings = LaunchSettings()
        _settings = State(initialValue: settings)
        _library = State(
            initialValue: GameDataLibrary(environment: ProcessInfo.processInfo.environment, remembered: settings.folder)
        )
    }

    var body: some Scene {
        Window("SwiftQuake", id: "launcher") {
            LauncherWindow(library: library, settings: settings)
        }
        .windowResizability(.contentSize)

        WindowGroup("Quake", id: "game", for: LaunchChoice.self) { $choice in
            if let choice {
                GameWindowView(choice: choice)
            }
        }
        .defaultSize(width: 960, height: 600)
        .restorationBehavior(.disabled)
    }
}

/// The launcher in its window: Play opens the game and closes the launcher.
///
/// It wraps ``LaunchView`` and supplies its `play` action: open the `game` window for the choice, then dismiss
/// the `launcher` window. ``SwiftQuakeApp`` creates it as the content of the launcher scene.
private struct LauncherWindow: View {
    /// The player's game data, passed to the launch view.
    let library: GameDataLibrary

    /// The remembered choices, passed to the launch view.
    let settings: LaunchSettings

    /// Opens a window by its scene identifier.
    @Environment(\.openWindow) private var openWindow

    /// Closes a window by its scene identifier.
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        LaunchView(library: library, settings: settings) { choice in
            openWindow(id: "game", value: choice)
            dismissWindow(id: "launcher")
        }
    }
}
