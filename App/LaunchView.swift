// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI

/// The first screen: names the game data in use, or explains how to provide it.
struct LaunchView: View {
    let library: GameDataLibrary

    var body: some View {
        VStack(spacing: 12) {
            Text("SwiftQuake")
                .font(.largeTitle.bold())
            switch library.status {
            case .notChosen:
                Text("Choose your Quake folder (the one containing id1) to play.")
                    .foregroundStyle(.secondary)
            case .found(let folder, let packNames):
                Text("Game data: \(folder.path)")
                Text(packNames.joined(separator: ", "))
                    .foregroundStyle(.secondary)
            case .unusable(let folder, let reason):
                Text("\(folder.path) cannot be used: \(reason)")
                    .foregroundStyle(.red)
            }
        }
        .multilineTextAlignment(.center)
        .padding(32)
    }
}
