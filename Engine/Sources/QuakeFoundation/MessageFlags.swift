// SPDX-License-Identifier: GPL-2.0-or-later
// Bit assignments from id Software's WinQuake protocol.h (U_*, SU_*, SND_*).

/// Which fields a compact entity update carries.
///
/// The low seven bits come from the command byte itself.
///
/// A compact entity update is a command byte with bit 7 set (``signal``), then optional extra bytes. Each
/// flag says whether one field is present in the update; a field whose flag is clear keeps the value from
/// the entity's baseline or its previous update. If ``moreBits`` is set, a second byte supplies bits 8–15.
/// The names and values follow WinQuake's `U_*` constants in `protocol.h`.
///
/// ```swift
/// let bits = UpdateFlags(rawValue: UInt16(command & 127) | 128)
/// if bits.contains(.model) { update.model = try byte() }
/// let longEntity = bits.contains(.longEntity)
/// ```
public struct UpdateFlags: OptionSet, Sendable, Hashable {
    /// The flags as the 16-bit value the protocol builds: the command byte in the low byte, the second
    /// flag byte in the high byte.
    public let rawValue: UInt16

    /// Creates a set of flags from the protocol's raw bits.
    ///
    /// - Parameter rawValue: The bits, with the command byte in the low byte and the extra byte in the
    ///   high byte.
    public init(rawValue: UInt16) { self.rawValue = rawValue }

    /// A second flag byte follows the command byte.
    public static let moreBits = UpdateFlags(rawValue: 1 << 0)

    /// The entity's x origin follows, as a coordinate.
    public static let originX = UpdateFlags(rawValue: 1 << 1)

    /// The entity's y origin follows, as a coordinate.
    public static let originY = UpdateFlags(rawValue: 1 << 2)

    /// The entity's z origin follows, as a coordinate.
    public static let originZ = UpdateFlags(rawValue: 1 << 3)

    /// The entity's yaw (the second angle) follows, as an angle byte.
    public static let yaw = UpdateFlags(rawValue: 1 << 4)

    /// Snap to the new position instead of interpolating.
    public static let noInterpolation = UpdateFlags(rawValue: 1 << 5)

    /// The entity's animation frame follows, as a byte.
    public static let frame = UpdateFlags(rawValue: 1 << 6)

    /// Set on every compact update: it is the command byte's marker bit.
    public static let signal = UpdateFlags(rawValue: 1 << 7)

    /// The entity's pitch (the first angle) follows, as an angle byte.
    public static let pitch = UpdateFlags(rawValue: 1 << 8)

    /// The entity's roll (the third angle) follows, as an angle byte.
    public static let roll = UpdateFlags(rawValue: 1 << 9)

    /// The entity's model index follows, as a byte.
    public static let model = UpdateFlags(rawValue: 1 << 10)

    /// The entity's colour-map (player colour) index follows, as a byte.
    public static let colormap = UpdateFlags(rawValue: 1 << 11)

    /// The entity's skin number follows, as a byte.
    public static let skin = UpdateFlags(rawValue: 1 << 12)

    /// The entity's ``EntityEffects`` follow, as a byte.
    public static let effects = UpdateFlags(rawValue: 1 << 13)

    /// The entity number is a short instead of a byte.
    public static let longEntity = UpdateFlags(rawValue: 1 << 14)

    /// The origin flag of each axis, x, y, z.
    ///
    /// Indexing it with an axis number lets a loop read or write the three origin fields in the order the
    /// protocol sends them.
    public static let originAxes: [UpdateFlags] = [.originX, .originY, .originZ]

    /// The angle flag of each axis: pitch, yaw, roll.
    ///
    /// The order is the order of the angle vector, which isn't the order of the bits: yaw is bit 4, below
    /// pitch and roll.
    public static let angleAxes: [UpdateFlags] = [.pitch, .yaw, .roll]
}

/// Which fields an `svc_clientdata` message carries.
///
/// The server sends the player's own state each frame in an `svc_clientdata` message that starts with a
/// 16-bit set of these flags. A flag marks a field that follows only when it differs from its default;
/// the item bits, health and ammunition are always sent. The names and values follow WinQuake's `SU_*`
/// constants in `protocol.h`.
///
/// ```swift
/// let flags = ClientDataFlags(rawValue: try unsignedShort())
/// if flags.contains(.viewHeight) { data.viewHeight = try char() }
/// data.isOnGround = flags.contains(.onGround)
/// ```
public struct ClientDataFlags: OptionSet, Sendable, Hashable {
    /// The flags as the 16-bit value on the wire.
    public let rawValue: UInt16

    /// Creates a set of flags from the wire value.
    ///
    /// - Parameter rawValue: The 16-bit flag value from the message.
    public init(rawValue: UInt16) { self.rawValue = rawValue }

    /// The view height follows, as a signed byte.
    public static let viewHeight = ClientDataFlags(rawValue: 1 << 0)

    /// The ideal pitch follows, as a signed byte.
    public static let idealPitch = ClientDataFlags(rawValue: 1 << 1)

    /// The pitch component of the view punch follows, as a signed byte.
    public static let punchPitch = ClientDataFlags(rawValue: 1 << 2)

    /// The yaw component of the view punch follows, as a signed byte.
    public static let punchYaw = ClientDataFlags(rawValue: 1 << 3)

    /// The roll component of the view punch follows, as a signed byte.
    public static let punchRoll = ClientDataFlags(rawValue: 1 << 4)

    /// The x component of the player's velocity follows, as a signed byte in units of 16.
    public static let velocityX = ClientDataFlags(rawValue: 1 << 5)

    /// The y component of the player's velocity follows, as a signed byte in units of 16.
    public static let velocityY = ClientDataFlags(rawValue: 1 << 6)

    /// The z component of the player's velocity follows, as a signed byte in units of 16.
    public static let velocityZ = ClientDataFlags(rawValue: 1 << 7)

    /// Bit 8, which nothing in the engine reads or sets.
    public static let aimEntity = ClientDataFlags(rawValue: 1 << 8)

    /// A flag for the player's item bits.
    ///
    /// The server always sets this flag, and the client reads the item bits whether or not it is set.
    public static let items = ClientDataFlags(rawValue: 1 << 9)

    /// A flag that says the player is standing on the ground.
    ///
    /// No field follows.
    public static let onGround = ClientDataFlags(rawValue: 1 << 10)

    /// A flag that says the player is in water.
    ///
    /// No field follows.
    public static let inWater = ClientDataFlags(rawValue: 1 << 11)

    /// The weapon model's animation frame follows, as a byte.
    public static let weaponFrame = ClientDataFlags(rawValue: 1 << 12)

    /// The armour value follows, as a byte.
    public static let armor = ClientDataFlags(rawValue: 1 << 13)

    /// The weapon model's index follows, as a byte.
    public static let weapon = ClientDataFlags(rawValue: 1 << 14)

    /// The view-punch flag of each axis: pitch, yaw, roll.
    public static let punchAxes: [ClientDataFlags] = [.punchPitch, .punchYaw, .punchRoll]

    /// The velocity flag of each axis: x, y, z.
    public static let velocityAxes: [ClientDataFlags] = [.velocityX, .velocityY, .velocityZ]
}

/// Which optional fields an `svc_sound` message carries.
///
/// An `svc_sound` message starts with one byte of these flags. A field that is absent takes its default
/// value, which keeps the usual sound to a few bytes. The values follow WinQuake's `SND_*` constants in
/// `protocol.h`.
///
/// ```swift
/// let fields = SoundFieldFlags(rawValue: UInt8(try byte()))
/// if fields.contains(.volume) { sound.volume = try byte() }
/// ```
public struct SoundFieldFlags: OptionSet, Sendable, Hashable {
    /// The flags as the byte on the wire.
    public let rawValue: UInt8

    /// Creates a set of flags from the wire byte.
    ///
    /// - Parameter rawValue: The flag byte from the message.
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    /// A volume byte follows; otherwise the sound plays at the default volume.
    public static let volume = SoundFieldFlags(rawValue: 1 << 0)

    /// An attenuation byte follows, in 64ths; otherwise the sound uses the default attenuation.
    public static let attenuation = SoundFieldFlags(rawValue: 1 << 1)
}

/// Visual effects the server sets on an entity (`EF_*` in WinQuake's server.h).
///
/// QuakeC sets an entity's `effects` field, the server sends it in an entity update (see
/// ``UpdateFlags/effects``) and the client's effects system turns each flag into particles or a
/// short-lived dynamic light around the entity every frame.
///
/// ```swift
/// if pose.effects.contains(.muzzleFlash) { addMuzzleFlashLight(at: pose.origin) }
/// ```
public struct EntityEffects: OptionSet, Sendable, Hashable, Codable {
    /// The effects as the byte the server sends.
    public let rawValue: UInt8

    /// Creates a set of effects from the wire byte.
    ///
    /// - Parameter rawValue: The effects byte, one bit for each effect.
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    /// A sphere of particles orbiting the entity.
    public static let brightField = EntityEffects(rawValue: 1 << 0)

    /// A short flash of light in front of the entity.
    public static let muzzleFlash = EntityEffects(rawValue: 1 << 1)

    /// A large dynamic light around the entity, about 400 units in radius.
    public static let brightLight = EntityEffects(rawValue: 1 << 2)

    /// A smaller dynamic light around the entity, about 200 units in radius.
    public static let dimLight = EntityEffects(rawValue: 1 << 3)
}
