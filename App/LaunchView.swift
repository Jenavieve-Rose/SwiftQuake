// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeMetalRenderer
import SwiftUI
import UniformTypeIdentifiers

/// The launcher: the data folder, the game (Quake or a mission pack), the renderer, and Play.
///
/// The form edits ``LaunchSettings``, which saves each change, and shows ``GameDataLibrary``'s state: whether
/// a folder is chosen and usable, and the progress of copying it into SwiftQuake's own folder. Play stays
/// disabled until the library has a folder to play from, the chosen game is one of its games, and no copy is
/// running. Pressing it builds a ``LaunchChoice`` and passes it to `play`.
///
/// ```swift
/// LaunchView(library: library, settings: settings) { choice in
///     openWindow(id: "game", value: choice)
/// }
/// ```
struct LaunchView: View {
    /// The player's game data: the chosen folder, the games in it and the state of the copy.
    let library: GameDataLibrary

    /// The remembered choices the form edits.
    @Bindable var settings: LaunchSettings

    /// Called with the player's choice when they press Play.
    let play: (LaunchChoice) -> Void

    /// A Boolean value that indicates whether the folder picker is showing.
    @State private var isChoosingFolder = false

    var body: some View {
        Form {
            if library.folder == nil {
                Section {
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Choose your Quake folder to play").font(.headline)
                            Text(
                                "SwiftQuake comes without the game's data. Choose the folder of your own copy of "
                                    + "Quake: the one that holds the id1 folder with pak0.pak, and pak1.pak for the "
                                    + "full game. Copies from Steam, GOG or the original CD all work."
                            )
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                    } icon: {
                        Image(systemName: "folder.badge.questionmark").font(.title2).foregroundStyle(.tint)
                    }
                }
            }
            Section {
                LabeledContent("Game data") {
                    HStack {
                        folderStatus
                        Spacer()
                        Button("Choose…") { isChoosingFolder = true }
                    }
                }
                copyStatus
            } footer: {
                Text(
                    "The folder that contains id1. SwiftQuake copies every game folder in it into its own folder in "
                        + "Application Support and plays from there; your folder is only read, never changed."
                )
                .foregroundStyle(.secondary)
            }
            Section {
                Picker("Game", selection: $settings.game) {
                    ForEach(library.games, id: \.self) { game in
                        Text(GameDataLibrary.title(of: game)).tag(game)
                    }
                }
                .pickerStyle(.radioGroup)
                .disabled(library.games.isEmpty)
                Picker("Renderer", selection: $settings.renderer) {
                    Text("Software").tag(GameDisplay.Backend.software)
                    Text("Metal").tag(GameDisplay.Backend.metal)
                }
                .pickerStyle(.segmented)
                Toggle("Start in full screen", isOn: $settings.startsFullScreen)
            } footer: {
                Text(rendererNote).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .safeAreaInset(edge: .bottom) {
            HStack {
                Spacer()
                Button("Play", action: start)
                    .keyboardShortcut(.defaultAction)
                    .controlSize(.large)
                    .disabled(choice == nil || isCopying)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .fileImporter(isPresented: $isChoosingFolder, allowedContentTypes: [.folder]) { result in
            guard case .success(let folder) = result else { return }
            library.choose(folder)
            settings.folder = library.folder
            if !library.games.contains(settings.game) { settings.game = "id1" }
            library.copyIntoLibrary()
        }
        .onAppear {
            if !library.games.contains(settings.game) { settings.game = "id1" }
            library.copyIntoLibrary()
        }
    }

    /// What the library says about the chosen folder: not chosen, the folder's name, or why it can't be used.
    @ViewBuilder private var folderStatus: some View {
        switch library.status {
        case .notChosen:
            Text("Not chosen").foregroundStyle(.secondary)
        case .found(let folder, _):
            Text(folder.deletingLastPathComponent().lastPathComponent)
                .help(folder.path)
        case .unusable(_, let reason):
            Text("Can't be used: \(reason)")
                .foregroundStyle(.red)
                .lineLimit(2)
        }
    }

    /// A Boolean value that indicates whether the library is copying the game's files.
    private var isCopying: Bool {
        if case .copying = library.copyState { true } else { false }
    }

    /// The progress of the copy while it runs, or why it failed; nothing when idle or done.
    ///
    /// A copy whose total size isn't known yet shows an indeterminate spinner and "Checking your game files".
    @ViewBuilder private var copyStatus: some View {
        switch library.copyState {
        case .copying(let copied, let total):
            VStack(alignment: .leading, spacing: 4) {
                if total > 0 {
                    ProgressView(value: Double(copied), total: Double(total))
                    Text("Copying your game files: \(Self.size(copied)) of \(Self.size(total))")
                } else {
                    ProgressView()
                    Text("Checking your game files…")
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        case .failed(let reason):
            Text("The copy failed (\(reason)). The game plays from your folder instead.")
                .font(.callout)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        case .idle, .done:
            EmptyView()
        }
    }

    /// Returns a byte count as text for the copy's progress line, such as "1.2 GB".
    ///
    /// - Parameter bytes: The number of bytes.
    /// - Returns: The count formatted in file-size style.
    private static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// The line under the renderer picker that describes the selected renderer.
    private var rendererNote: String {
        switch settings.renderer {
        case .software: "The original 320×200 picture, scaled by whole numbers with square pixels."
        case .metal: "Drawn by the GPU at the window's full resolution."
        }
    }

    /// What Play would launch, or `nil` when the library has no folder to play from or doesn't hold the
    /// selected game.
    private var choice: LaunchChoice? {
        guard let folder = library.playFolder, library.games.contains(settings.game) else { return nil }
        return LaunchChoice(
            folder: folder, game: settings.game, renderer: settings.renderer.rawValue,
            startsFullScreen: settings.startsFullScreen, originalFolder: library.folder)
    }

    /// Passes the current ``choice`` to `play`, if there is one.
    private func start() {
        if let choice { play(choice) }
    }
}
