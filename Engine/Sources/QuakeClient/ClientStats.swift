// SPDX-License-Identifier: GPL-2.0-or-later
// Stat slots and item bits from id Software's WinQuake quakedef.h (STAT_*, IT_*).

/// The named slots of the client's 32 HUD statistics.
public enum ClientStat: Int, Sendable, CaseIterable {
    case health = 0
    case frags = 1
    /// The view weapon's model precache index.
    case weapon = 2
    case ammo = 3
    case armor = 4
    case weaponFrame = 5
    case shells = 6
    case nails = 7
    case rockets = 8
    case cells = 9
    case activeWeapon = 10
    case totalSecrets = 11
    case totalMonsters = 12
    case secrets = 13
    case monsters = 14
}

/// The client's HUD statistics: 32 integer slots, some named by `ClientStat`.
public struct ClientStats: Sendable, Equatable {
    public static let count = 32

    public private(set) var values = [Int](repeating: 0, count: count)

    public init() {}

    public subscript(stat: ClientStat) -> Int {
        get { values[stat.rawValue] }
        set { values[stat.rawValue] = newValue }
    }

    /// Sets a slot by number. The parser has already checked `index` is below `count`.
    mutating func set(index: Int, to value: Int) {
        values[index] = value
    }
}

/// The player's inventory bits as sent in `svc_clientdata`.
public struct ItemFlags: OptionSet, Sendable, Hashable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    public static let invisibility = ItemFlags(rawValue: 1 << 19)
    public static let invulnerability = ItemFlags(rawValue: 1 << 20)
    public static let suit = ItemFlags(rawValue: 1 << 21)
    public static let quad = ItemFlags(rawValue: 1 << 22)

    /// Every bit position, for tracking when each item was picked up.
    public static let bitCount = 32
}
