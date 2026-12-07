// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI

/// The SwiftQuake application. Phase 0 ships only the shell: a window that reports whether
/// game data has been found. The game view and frame loop arrive in later phases.
@main
struct SwiftQuakeApp: App {
    @State private var library = GameDataLibrary(environment: ProcessInfo.processInfo.environment)

    var body: some Scene {
        WindowGroup("SwiftQuake") {
            LaunchView(library: library)
                .frame(minWidth: 480, minHeight: 300)
        }
    }
}
