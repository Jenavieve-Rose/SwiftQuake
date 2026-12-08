// SPDX-License-Identifier: GPL-2.0-or-later
// Values follow id Software's WinQuake server.h (MOVETYPE_*, SOLID_*, DAMAGE_*, FL_*, EF_*) and
// world.h (MOVE_*).

/// How an entity moves each frame (`movetype`).
public enum MoveType: Int32, Sendable {
    case none = 0
    case angleNoClip = 1
    case angleClip = 2
    case walk = 3
    case step = 4
    case fly = 5
    case toss = 6
    case push = 7
    case noClip = 8
    case flyMissile = 9
    case bounce = 10
}

/// How other entities collide with an entity (`solid`).
public enum SolidKind: Int32, Sendable {
    /// Never collides.
    case notSolid = 0
    /// Touches, but never blocks.
    case trigger = 1
    case boundingBox = 2
    /// A box that slides along walls, as players and monsters do.
    case slidingBox = 3
    /// A brush model; needs `MoveType.push`.
    case bsp = 4
}

/// Whether an entity can be hurt, and whether `aim` helps hit it (`takedamage`).
enum DamageKind: Float {
    case no = 0
    case yes = 1
    case aim = 2
}

/// Entity flags (`flags`).
public struct EntityFlags: OptionSet, Sendable, Hashable {
    public let rawValue: Int32
    public init(rawValue: Int32) { self.rawValue = rawValue }

    public static let fly = EntityFlags(rawValue: 1)
    public static let swim = EntityFlags(rawValue: 2)
    public static let conveyor = EntityFlags(rawValue: 4)
    public static let client = EntityFlags(rawValue: 8)
    public static let inWater = EntityFlags(rawValue: 16)
    public static let monster = EntityFlags(rawValue: 32)
    public static let godMode = EntityFlags(rawValue: 64)
    public static let noTarget = EntityFlags(rawValue: 128)
    public static let item = EntityFlags(rawValue: 256)
    public static let onGround = EntityFlags(rawValue: 512)
    public static let partialGround = EntityFlags(rawValue: 1024)
    public static let waterJump = EntityFlags(rawValue: 2048)
    public static let jumpReleased = EntityFlags(rawValue: 4096)
}

/// What a trace collides with (`MOVE_NORMAL`, `MOVE_NOMONSTERS`, `MOVE_MISSILE`).
public enum MoveKind: Int32, Sendable {
    case normal = 0
    /// Only brush models block.
    case noMonsters = 1
    /// Monsters are 15 units larger on every side, so missiles hit them more easily.
    case missile = 2
}
