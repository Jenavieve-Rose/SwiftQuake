// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI

/// The SwiftQuake application: a launcher that picks the data, the game and the renderer, then the game window.
@main
struct SwiftQuakeApp: App {
    @State private var settings: LaunchSettings
    @State private var library: GameDataLibrary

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
private struct LauncherWindow: View {
    let library: GameDataLibrary
    let settings: LaunchSettings
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        LaunchView(library: library, settings: settings) { choice in
            openWindow(id: "game", value: choice)
            dismissWindow(id: "launcher")
        }
    }
}
