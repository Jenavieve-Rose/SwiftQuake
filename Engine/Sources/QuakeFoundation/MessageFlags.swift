// SPDX-License-Identifier: GPL-2.0-or-later
// Bit assignments from id Software's WinQuake protocol.h (U_*, SU_*, SND_*).

/// Which fields a compact entity update carries. The low seven bits come from the command byte itself.
public struct UpdateFlags: OptionSet, Sendable, Hashable {
    public let rawValue: UInt16
    public init(rawValue: UInt16) { self.rawValue = rawValue }

    /// A second flag byte follows the command byte.
    public static let moreBits = UpdateFlags(rawValue: 1 << 0)
    public static let originX = UpdateFlags(rawValue: 1 << 1)
    public static let originY = UpdateFlags(rawValue: 1 << 2)
    public static let originZ = UpdateFlags(rawValue: 1 << 3)
    public static let yaw = UpdateFlags(rawValue: 1 << 4)
    /// Snap to the new position instead of interpolating.
    public static let noInterpolation = UpdateFlags(rawValue: 1 << 5)
    public static let frame = UpdateFlags(rawValue: 1 << 6)
    /// Set on every compact update: it is the command byte's marker bit.
    public static let signal = UpdateFlags(rawValue: 1 << 7)
    public static let pitch = UpdateFlags(rawValue: 1 << 8)
    public static let roll = UpdateFlags(rawValue: 1 << 9)
    public static let model = UpdateFlags(rawValue: 1 << 10)
    public static let colormap = UpdateFlags(rawValue: 1 << 11)
    public static let skin = UpdateFlags(rawValue: 1 << 12)
    public static let effects = UpdateFlags(rawValue: 1 << 13)
    /// The entity number is a short instead of a byte.
    public static let longEntity = UpdateFlags(rawValue: 1 << 14)

    /// The origin flag of each axis, x, y, z.
    public static let originAxes: [UpdateFlags] = [.originX, .originY, .originZ]
    /// The angle flag of each axis: pitch, yaw, roll.
    public static let angleAxes: [UpdateFlags] = [.pitch, .yaw, .roll]
}

/// Which fields an `svc_clientdata` message carries.
public struct ClientDataFlags: OptionSet, Sendable, Hashable {
    public let rawValue: UInt16
    public init(rawValue: UInt16) { self.rawValue = rawValue }

    public static let viewHeight = ClientDataFlags(rawValue: 1 << 0)
    public static let idealPitch = ClientDataFlags(rawValue: 1 << 1)
    public static let punchPitch = ClientDataFlags(rawValue: 1 << 2)
    public static let punchYaw = ClientDataFlags(rawValue: 1 << 3)
    public static let punchRoll = ClientDataFlags(rawValue: 1 << 4)
    public static let velocityX = ClientDataFlags(rawValue: 1 << 5)
    public static let velocityY = ClientDataFlags(rawValue: 1 << 6)
    public static let velocityZ = ClientDataFlags(rawValue: 1 << 7)
    public static let aimEntity = ClientDataFlags(rawValue: 1 << 8)
    public static let items = ClientDataFlags(rawValue: 1 << 9)
    public static let onGround = ClientDataFlags(rawValue: 1 << 10)
    public static let inWater = ClientDataFlags(rawValue: 1 << 11)
    public static let weaponFrame = ClientDataFlags(rawValue: 1 << 12)
    public static let armor = ClientDataFlags(rawValue: 1 << 13)
    public static let weapon = ClientDataFlags(rawValue: 1 << 14)

    public static let punchAxes: [ClientDataFlags] = [.punchPitch, .punchYaw, .punchRoll]
    public static let velocityAxes: [ClientDataFlags] = [.velocityX, .velocityY, .velocityZ]
}

/// Which optional fields an `svc_sound` message carries.
public struct SoundFieldFlags: OptionSet, Sendable, Hashable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let volume = SoundFieldFlags(rawValue: 1 << 0)
    public static let attenuation = SoundFieldFlags(rawValue: 1 << 1)
}

/// Visual effects the server sets on an entity (`EF_*` in WinQuake's server.h).
public struct EntityEffects: OptionSet, Sendable, Hashable, Codable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    /// A sphere of particles orbiting the entity.
    public static let brightField = EntityEffects(rawValue: 1 << 0)
    /// A short flash of light in front of the entity.
    public static let muzzleFlash = EntityEffects(rawValue: 1 << 1)
    public static let brightLight = EntityEffects(rawValue: 1 << 2)
    public static let dimLight = EntityEffects(rawValue: 1 << 3)
}
