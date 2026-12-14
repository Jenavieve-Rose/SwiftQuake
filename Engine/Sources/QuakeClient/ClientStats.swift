// SPDX-License-Identifier: GPL-2.0-or-later
// Stat slots and item bits from id Software's WinQuake quakedef.h (STAT_*, IT_*).

/// The named slots of the client's 32 HUD statistics.
///
/// The server sends the statistics as numbered slots (`svc_updatestat`, and the fixed fields of
/// `svc_clientdata`). WinQuake names the first fifteen `STAT_*`; this enumeration names them the same way,
/// and the raw value is the slot's index in ``ClientStats/values``. The status bar and the scoreboard read
/// them through ``ClientStats/subscript(_:)``.
///
/// ```swift
/// let health = hud.stats[.health]
/// let shells = hud.stats[.shells]
/// ```
public enum ClientStat: Int, Sendable, CaseIterable {
    /// The player's health (`STAT_HEALTH`).
    case health = 0

    /// The player's frag count (`STAT_FRAGS`).
    case frags = 1

    /// The view weapon's model precache index.
    case weapon = 2

    /// The count of the ammo the current weapon uses (`STAT_AMMO`).
    case ammo = 3

    /// The player's armour value (`STAT_ARMOR`).
    case armor = 4

    /// The view weapon's current animation frame (`STAT_WEAPONFRAME`).
    case weaponFrame = 5

    /// The player's shotgun shells (`STAT_SHELLS`).
    case shells = 6

    /// The player's nails (`STAT_NAILS`).
    case nails = 7

    /// The player's rockets (`STAT_ROCKETS`).
    case rockets = 8

    /// The player's cells (`STAT_CELLS`).
    case cells = 9

    /// The weapon the player has in hand, as the bit of the weapon's inventory item (`STAT_ACTIVEWEAPON`).
    case activeWeapon = 10

    /// The number of secrets on the level (`STAT_TOTALSECRETS`).
    case totalSecrets = 11

    /// The number of monsters on the level (`STAT_TOTALMONSTERS`).
    case totalMonsters = 12

    /// The number of secrets the player has found (`STAT_SECRETS`).
    case secrets = 13

    /// The number of monsters the player has killed (`STAT_MONSTERS`).
    case monsters = 14
}

/// The client's HUD statistics: 32 integer slots, some named by `ClientStat`.
///
/// The server fills the slots, and the status bar, the scoreboard and the intermission read them. A slot
/// that the server hasn't set is 0. Slots past the fifteen that ``ClientStat`` names are still stored, and
/// can be read through ``values``.
///
/// ```swift
/// var stats = ClientStats()
/// stats[.health] = 100
/// let armor = stats[.armor]
/// let slot = stats.values[ClientStat.shells.rawValue]
/// ```
public struct ClientStats: Sendable, Equatable {
    /// The number of slots, as WinQuake's `MAX_CL_STATS`.
    public static let count = 32

    /// Every slot, indexed by ``ClientStat`` raw value for the named ones.
    public private(set) var values = [Int](repeating: 0, count: count)

    /// Creates statistics with every slot 0.
    public init() {}

    /// Accesses the slot that `stat` names.
    ///
    /// - Parameter stat: The named slot.
    /// - Returns: The slot's value.
    public subscript(stat: ClientStat) -> Int {
        get { values[stat.rawValue] }
        set { values[stat.rawValue] = newValue }
    }

    /// Sets a slot by number.
    ///
    /// The parser has already checked `index` is below `count`.
    ///
    /// - Parameters:
    ///   - index: The slot, from 0 to `count - 1`.
    ///   - value: The slot's new value.
    mutating func set(index: Int, to value: Int) {
        values[index] = value
    }
}

/// The player's inventory bits as sent in `svc_clientdata`.
///
/// Only the four powerup bits are named here; the weapon and key bits of WinQuake's `IT_*` aren't. The
/// client keeps the latest set in its state, and notes when each bit was gained so the status bar can flash
/// it. ``bitCount`` is the number of bit positions.
///
/// ```swift
/// if hud.items.contains(.quad) { drawQuadIcon() }
/// ```
public struct ItemFlags: OptionSet, Sendable, Hashable {
    /// The bits as sent by the server.
    public let rawValue: UInt32

    /// Creates a set from the bits the server sent.
    ///
    /// - Parameter rawValue: The inventory bits.
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    /// The ring of shadows (`IT_INVISIBILITY`), bit 19.
    public static let invisibility = ItemFlags(rawValue: 1 << 19)

    /// The pentagram of protection (`IT_INVULNERABILITY`), bit 20.
    public static let invulnerability = ItemFlags(rawValue: 1 << 20)

    /// The biosuit (`IT_SUIT`), bit 21.
    public static let suit = ItemFlags(rawValue: 1 << 21)

    /// The quad damage powerup (`IT_QUAD`), bit 22.
    public static let quad = ItemFlags(rawValue: 1 << 22)

    /// Every bit position, for tracking when each item was picked up.
    public static let bitCount = 32
}
