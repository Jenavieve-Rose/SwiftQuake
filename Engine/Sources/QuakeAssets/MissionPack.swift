// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake common.c (`standard_quake`, `rogue`, `hipnotic`, COM_InitArgv) and vkQuake
// 1.37's common.c (COM_AddGameDirectory), which also treats `quoth` as hipnotic (decision D-29).
import Foundation

/// A mission pack that WinQuake 1.09 knows by name.
///
/// Each pack changes a few things in the engine: the status bar draws the pack's weapons and items, `give`
/// knows its weapons and ammunition, and the server sends the active weapon as a bit number rather than the
/// bit itself, because the packs' weapons do not fit in a byte.
///
/// WinQuake turns them on with `-hipnotic` and `-rogue`, which also load the pack's folder. SwiftQuake turns
/// them on whenever that folder is the game (`-game hipnotic`, `-game rogue`), as later ports do, so the
/// launcher's choice of game is enough. A `quoth` folder is played with hipnotic's rules, as in vkQuake.
///
/// ```swift
/// let files = try GameFileSystem(directory: base, game: "hipnotic")
/// files.missionPack  // .hipnotic
/// ```
public enum MissionPack: String, Sendable, CaseIterable {
    /// *Scourge of Armagon*, by Hipnotic Interactive.
    case hipnotic

    /// *Dissolution of Eternity*, by Rogue Entertainment.
    case rogue

    /// Creates the pack whose rules a game folder turns on, or returns `nil` if the folder turns on neither.
    ///
    /// `hipnotic` and `quoth` give ``hipnotic``, and `rogue` gives ``rogue``.
    ///
    /// - Parameter folder: The game folder's name, in any case.
    public init?(folder: String) {
        switch folder.lowercased() {
        case "hipnotic", "quoth": self = .hipnotic
        case "rogue": self = .rogue
        default: return nil
        }
    }
}

extension GameFileSystem {
    /// The mission pack whose rules apply, or `nil` for `id1` and any other mod (`standard_quake`).
    ///
    /// Of several stacked folders, the one searched first that names a pack decides.
    public var missionPack: MissionPack? {
        gameNames.reversed().lazy.compactMap(MissionPack.init(folder:)).first
    }
}
