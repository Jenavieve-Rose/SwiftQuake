// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake common.c (`standard_quake`, `rogue`, `hipnotic`, COM_InitArgv).
import Foundation

/// A mission pack that WinQuake 1.09 knows by name.
///
/// Each pack changes a few things in the engine: the status bar draws the pack's weapons and items, `give`
/// knows its weapons and ammunition, and the server sends the active weapon as a bit number rather than the
/// bit itself, because the packs' weapons do not fit in a byte.
///
/// WinQuake turns them on with `-hipnotic` and `-rogue`, which also load the pack's folder. SwiftQuake turns
/// them on whenever that folder is the game (`-game hipnotic`, `-game rogue`), as later ports do, so the
/// launcher's choice of game is enough.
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
}

extension GameFileSystem {
    /// The mission pack this game folder is, or `nil` for `id1` and any other mod (`standard_quake`).
    public var missionPack: MissionPack? {
        MissionPack(rawValue: directory.lastPathComponent.lowercased())
    }
}
