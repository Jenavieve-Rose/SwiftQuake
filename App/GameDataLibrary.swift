// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Observation
import QuakeAssets

/// Tracks the player's chosen game data folder, whether its packs can be mounted, and which games it holds, and
/// copies it into SwiftQuake's own folder in Application Support, where the game then runs from.
///
/// The chosen folder is only ever read. It comes from the launcher's folder picker, remembered between launches,
/// or from the `SWIFTQUAKE_DATA` environment variable, which wins when set. When it is gone (a drive unplugged,
/// say), the copy is used on its own.
///
/// The launcher creates one and reads its observable ``status``, ``games`` and ``copyState`` to draw its form.
/// ``choose(_:)`` checks a folder, ``copyIntoLibrary()`` copies it, and ``playFolder`` says where the game
/// should run from once the player presses Play.
///
/// ```swift
/// let library = GameDataLibrary(environment: ProcessInfo.processInfo.environment, remembered: settings.folder)
/// library.choose(folder)
/// library.copyIntoLibrary()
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

    /// Copying the chosen folder into the library.
    ///
    /// ``copyIntoLibrary()`` moves it from ``idle`` through ``copying(copied:total:)`` to ``done`` or
    /// ``failed(_:)``. Choosing a folder resets it to ``idle``. ``playFolder`` uses the library once it is
    /// ``done``.
    ///
    /// ```swift
    /// if case .copying(let copied, let total) = library.copyState, total > 0 {
    ///     print(Double(copied) / Double(total))
    /// }
    /// ```
    enum CopyState: Equatable {
        /// No copy is running or has finished since a folder was chosen.
        case idle

        /// A copy is running.
        ///
        /// - `copied`: The bytes copied so far.
        /// - `total`: The bytes to copy in all, or 0 until the total is known.
        case copying(copied: Int64, total: Int64)

        /// The library holds a complete copy.
        case done

        /// The copy stopped with the given reason, which is shown to the player.
        case failed(String)
    }

    /// The name of the environment variable that gives a game data folder, which wins over the remembered one.
    static let environmentKey = "SWIFTQUAKE_DATA"

    /// `~/Library/Application Support/SwiftQuake`: a copy of each game folder, named as it is (`id1`, `hipnotic`,
    /// `rogue`, …), with that game's `config.cfg` and saves beside its files.
    static var defaultLibraryFolder: URL {
        URL.applicationSupportDirectory.appending(path: "SwiftQuake", directoryHint: .isDirectory)
    }

    /// Whether the chosen folder can be used.
    private(set) var status: Status = .notChosen

    /// `id1` and the mission packs or mods beside it: the `-game` folders the launcher offers.
    private(set) var games: [String] = []

    /// How the copy into the library is going.
    private(set) var copyState = CopyState.idle

    /// A Boolean value that indicates whether the library holds another version of one of the chosen folder's games.
    ///
    /// ``copyIntoLibrary()`` sets it, and ``playFolder`` then stays with the chosen folder.
    private(set) var holdsOtherVersion = false

    /// The folder the copy is made into.
    let libraryFolder: URL

    /// Creates a library and chooses a folder if the environment or the remembered choice gives one.
    ///
    /// The environment variable wins over `remembered`. If `remembered` is no longer usable but the library
    /// already holds a game, the library folder is chosen instead.
    ///
    /// ```swift
    /// let library = GameDataLibrary(environment: ["SWIFTQUAKE_DATA": "/Games/Quake"])
    /// ```
    ///
    /// - Parameters:
    ///   - environment: The process environment, searched for `SWIFTQUAKE_DATA`.
    ///   - remembered: The folder the player chose in an earlier launch, or `nil`.
    ///   - libraryFolder: The folder to copy into, or `nil` for ``defaultLibraryFolder``.
    init(environment: [String: String] = [:], remembered: URL? = nil, libraryFolder: URL? = nil) {
        self.libraryFolder = libraryFolder ?? Self.defaultLibraryFolder
        if let configured = environment[Self.environmentKey], !configured.isEmpty {
            choose(URL(filePath: configured, directoryHint: .isDirectory))
        } else if let remembered {
            choose(remembered)
            // The original is gone, but an earlier copy can still be played.
            if case .unusable = status, Self.holdsGame(self.libraryFolder) { choose(self.libraryFolder) }
        }
    }

    /// The folder the game runs from: the library once the copy is complete, else the chosen folder.
    ///
    /// It is also the chosen folder when the library holds another version of one of its games, so that the
    /// player gets the version they chose.
    var playFolder: URL? {
        guard folder != nil else { return nil }
        return copyState == .done && !holdsOtherVersion ? libraryFolder : folder
    }

    /// Copies whatever the library lacks from the chosen folder, off the main thread.
    ///
    /// Files already copied are kept, so this is quick after the first time.
    ///
    /// Nothing happens when no folder is chosen or a copy is already running. Progress and the result appear in
    /// ``copyState``.
    func copyIntoLibrary() {
        guard let folder else { return }
        if case .copying = copyState { return }
        let library = libraryFolder
        copyState = .copying(copied: 0, total: 0)
        Task.detached(priority: .userInitiated) {
            do {
                let copy = try GameFolderCopy(from: folder, into: library)
                let total = copy.totalBytes
                await MainActor.run {
                    self.copyState = .copying(copied: 0, total: total)
                    self.holdsOtherVersion = !copy.conflictingGames.isEmpty
                }
                try copy.perform { copied in
                    Task { @MainActor in
                        if case .copying = self.copyState { self.copyState = .copying(copied: copied, total: total) }
                    }
                }
                await MainActor.run { self.copyState = .done }
            } catch {
                let reason = (error as? CocoaError)?.localizedDescription ?? String(describing: error)
                await MainActor.run { self.copyState = .failed(reason) }
            }
        }
    }

    /// Returns `true` if `folder` can be mounted and holds at least one pack; otherwise, `false`.
    ///
    /// - Parameter folder: The folder to look in.
    /// - Returns: Whether `folder` holds a game's packs.
    private static func holdsGame(_ folder: URL) -> Bool {
        (try? GameFileSystem(directory: folder))?.packs.isEmpty == false
    }

    /// The mounted game folder, or `nil` unless ``status`` is ``Status/found(folder:packNames:)``.
    var folder: URL? {
        if case .found(let folder, _) = status { folder } else { nil }
    }

    /// Mounts the folder's packs and records the outcome.
    ///
    /// Choosing a folder ends any earlier copy's state, so ``copyState`` returns to ``CopyState/idle``. The
    /// result is in ``status``, and ``games`` lists the game folders found, or is empty when the folder
    /// is unusable.
    ///
    /// - Parameter folder: The folder to use, which holds `pak0.pak` or has an `id1` folder that does.
    func choose(_ folder: URL) {
        copyState = .idle
        holdsOtherVersion = false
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

    /// Returns the name the launcher shows for a game folder.
    ///
    /// ```swift
    /// GameDataLibrary.title(of: "hipnotic")  // "Mission Pack 1 (hipnotic)"
    /// GameDataLibrary.title(of: "mymod")  // "mymod"
    /// ```
    ///
    /// - Parameter game: The game folder's name, such as `id1`.
    /// - Returns: A readable title for `id1`, `hipnotic` and `rogue`, and `game` itself for any other.
    static func title(of game: String) -> String {
        switch game {
        case "id1": "Quake"
        case "hipnotic": "Mission Pack 1 (hipnotic)"
        case "rogue": "Mission Pack 2 (rogue)"
        default: game
        }
    }
}
