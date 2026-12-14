// SPDX-License-Identifier: GPL-2.0-or-later
// Values follow id Software's WinQuake server.h (MOVETYPE_*, SOLID_*, DAMAGE_*, FL_*, EF_*) and
// world.h (MOVE_*).

/// How an entity moves each frame (`movetype`).
///
/// QuakeC sets an entity's `movetype` field to one of these values, and the server's physics step picks
/// its behaviour for the entity from it. The raw values are the `MOVETYPE_*` numbers of WinQuake's
/// `server.h`, so they match the numbers QuakeC programs use. The two later values that file defines,
/// `MOVETYPE_BOUNCEMISSILE` and `MOVETYPE_FOLLOW`, aren't part of this enumeration.
///
/// ```swift
/// let type = MoveType(rawValue: Int32(movetype))
/// if type == .push { /* a door or platform: pushes whatever is in its way */ }
/// ```
public enum MoveType: Int32, Sendable {
    /// The entity never moves.
    case none = 0

    /// The entity turns to its angles but doesn't collide with anything (`MOVETYPE_ANGLENOCLIP`).
    case angleNoClip = 1

    /// The entity turns to its angles and collides as it goes (`MOVETYPE_ANGLECLIP`).
    case angleClip = 2

    /// A walking entity, such as a player: gravity applies, and it slides along what it hits.
    case walk = 3

    /// A walking monster: gravity applies, with special handling at ledges.
    case step = 4

    /// The entity flies under its own velocity, with no gravity.
    case fly = 5

    /// A thrown object, such as a grenade or a dropped item: gravity applies.
    case toss = 6

    /// An entity that doesn't collide with the world and pushes or crushes what it meets, as a door or
    /// platform does.
    case push = 7

    /// The entity moves through everything, as a player in `noclip` mode does.
    case noClip = 8

    /// A missile: it flies, and monsters it passes are given extra size so it hits them more easily.
    case flyMissile = 9

    /// A thrown object that bounces off what it hits.
    case bounce = 10
}

/// How other entities collide with an entity (`solid`).
///
/// QuakeC sets an entity's `solid` field to one of these values. The raw values are the `SOLID_*` numbers
/// of WinQuake's `server.h`.
///
/// ```swift
/// let blocks = SolidKind(rawValue: Int32(solid)).map { $0 != .notSolid && $0 != .trigger } ?? false
/// ```
public enum SolidKind: Int32, Sendable {
    /// Never collides.
    case notSolid = 0

    /// Touches, but never blocks.
    case trigger = 1

    /// A box that touches and blocks (`SOLID_BBOX`).
    case boundingBox = 2

    /// A box that slides along walls, as players and monsters do.
    case slidingBox = 3

    /// A brush model; needs `MoveType.push`.
    case bsp = 4
}

/// Whether an entity can be hurt, and whether `aim` helps hit it (`takedamage`).
///
/// QuakeC stores the value in an entity's `takedamage` field as a float. The raw values are the
/// `DAMAGE_*` numbers of WinQuake's `server.h`.
///
/// ```swift
/// let aimable = entities[candidate, fields.takeDamage] == DamageKind.aim.rawValue
/// ```
enum DamageKind: Float {
    /// The entity can't be hurt.
    case no = 0

    /// The entity can be hurt.
    case yes = 1

    /// The entity can be hurt, and the `aim` function considers it a target.
    case aim = 2
}

/// Entity flags (`flags`).
///
/// An option set over the bits of an entity's `flags` field. The server and QuakeC both read and write
/// the field, so the values are the `FL_*` numbers of WinQuake's `server.h`.
///
/// ```swift
/// var flags = machine.entities.flags(entity, fields)
/// flags.remove(.onGround)
/// if flags.contains(.waterJump) { return }
/// ```
public struct EntityFlags: OptionSet, Sendable, Hashable {
    /// The flags as the number stored in the entity's `flags` field.
    public let rawValue: Int32

    /// Creates a set of flags from the number stored in an entity's `flags` field.
    ///
    /// - Parameter rawValue: The bits of the field.
    public init(rawValue: Int32) { self.rawValue = rawValue }

    /// The entity flies, so it needs no ground under it.
    public static let fly = EntityFlags(rawValue: 1)

    /// The entity swims, so it needs no ground under it.
    public static let swim = EntityFlags(rawValue: 2)

    /// Marks a conveyor (`FL_CONVEYOR`).
    ///
    /// WinQuake's `sv_phys.c` reads the flag only in code built for Quake 2, so the server here doesn't
    /// act on it.
    public static let conveyor = EntityFlags(rawValue: 4)

    /// The entity is a connected player.
    public static let client = EntityFlags(rawValue: 8)

    /// The entity is in water.
    public static let inWater = EntityFlags(rawValue: 16)

    /// The entity is a monster.
    public static let monster = EntityFlags(rawValue: 32)

    /// The entity takes no damage.
    public static let godMode = EntityFlags(rawValue: 64)

    /// Monsters don't notice the entity.
    public static let noTarget = EntityFlags(rawValue: 128)

    /// The entity is a pickup item.
    public static let item = EntityFlags(rawValue: 256)

    /// The entity is standing on something.
    public static let onGround = EntityFlags(rawValue: 512)

    /// Only some of the corners of the entity's box have ground under them.
    public static let partialGround = EntityFlags(rawValue: 1024)

    /// The player is jumping out of water.
    public static let waterJump = EntityFlags(rawValue: 2048)

    /// The player has let go of the jump button since the last jump, so another jump is allowed.
    public static let jumpReleased = EntityFlags(rawValue: 4096)
}

/// What a trace collides with (`MOVE_NORMAL`, `MOVE_NOMONSTERS`, `MOVE_MISSILE`).
///
/// The raw values are the `MOVE_*` numbers of WinQuake's `world.h`, which QuakeC passes to `traceline`
/// as its `nomonsters` argument.
///
/// ```swift
/// let kind = MoveKind(rawValue: Int32(nomonsters)) ?? .normal
/// ```
public enum MoveKind: Int32, Sendable {
    /// Everything that is solid blocks.
    case normal = 0

    /// Only brush models block.
    case noMonsters = 1

    /// Monsters are 15 units larger on every side, so missiles hit them more easily.
    case missile = 2
}
