// SPDX-License-Identifier: GPL-2.0-or-later
// Kinds and payloads from id Software's WinQuake protocol.h (TE_*) and cl_tent.c (CL_ParseTEnt).

/// The wire code of an `svc_temp_entity` message.
///
/// The code is the first byte after the message's opcode and says which effect follows and what the rest
/// of the message holds. The parser turns each into a ``TemporaryEntity``. The raw values are WinQuake's
/// `TE_*` numbers in `protocol.h`.
///
/// ```swift
/// guard let kind = TemporaryEntityKind(rawValue: code) else { throw ProtocolViolation("unknown") }
/// ```
public enum TemporaryEntityKind: UInt8, Sendable, CaseIterable {
    /// A spike or nail hitting a surface (`TE_SPIKE`).
    case spike = 0

    /// A super spike or super nail hitting a surface (`TE_SUPERSPIKE`).
    case superSpike = 1

    /// A bullet hitting a surface (`TE_GUNSHOT`).
    case gunshot = 2

    /// A rocket or grenade explosion (`TE_EXPLOSION`).
    case explosion = 3

    /// The tarbaby's explosion (`TE_TAREXPLOSION`).
    case tarbabyExplosion = 4

    /// A lightning beam from an entity to a point (`TE_LIGHTNING1`).
    case lightning1 = 5

    /// A lightning beam drawn with a different model (`TE_LIGHTNING2`).
    case lightning2 = 6

    /// A wizard's spike hitting a surface (`TE_WIZSPIKE`).
    case wizardSpike = 7

    /// A knight's spike hitting a surface (`TE_KNIGHTSPIKE`).
    case knightSpike = 8

    /// A lightning beam drawn with a third model (`TE_LIGHTNING3`).
    case lightning3 = 9

    /// A splash of lava particles (`TE_LAVASPLASH`).
    case lavaSplash = 10

    /// The flash of a teleport (`TE_TELEPORT`).
    case teleport = 11

    /// An explosion with its own range of palette colours (`TE_EXPLOSION2`).
    case coloredExplosion = 12

    /// A beam from an entity to a point (`TE_BEAM`).
    case beam = 13
}

/// A beam drawn as a chain of model segments from an entity to an end point.
///
/// The kind chooses the model each segment draws. It comes from the ``TemporaryEntityKind`` of the
/// message that started the beam, and is carried by ``TemporaryEntity/beam(_:entity:start:end:)``.
///
/// ```swift
/// let model = BeamKind.lightning2.modelPath  // "progs/bolt2.mdl"
/// ```
public enum BeamKind: Sendable, Equatable, CaseIterable {
    /// A lightning beam, drawn with `progs/bolt.mdl`, from ``TemporaryEntityKind/lightning1``.
    case lightning1

    /// A lightning beam, drawn with `progs/bolt2.mdl`, from ``TemporaryEntityKind/lightning2``.
    case lightning2

    /// A lightning beam, drawn with `progs/bolt3.mdl`, from ``TemporaryEntityKind/lightning3``.
    case lightning3

    /// A beam drawn with `progs/beam.mdl`, from ``TemporaryEntityKind/beam``.
    case grapple

    /// The path of the model each segment draws, from `CL_ParseTEnt`.
    public var modelPath: String {
        switch self {
        case .lightning1: "progs/bolt.mdl"
        case .lightning2: "progs/bolt2.mdl"
        case .lightning3: "progs/bolt3.mdl"
        case .grapple: "progs/beam.mdl"
        }
    }
}

/// A short-lived effect the server asks the client to create.
///
/// The message parser makes one from each `svc_temp_entity` message (`CL_ParseTEnt`), and the effects
/// system turns it into particles, a light, a beam or a sound. Positions are in world units.
///
/// ```swift
/// let effect = TemporaryEntity.explosion(origin: [128, 64, 24])
/// let sound = effects.spawn(effect, time: clientTime, random: &random)
/// ```
public enum TemporaryEntity: Sendable, Equatable {
    /// A spike, nail or bullet hitting a wall: a small puff of particles and, for spikes, a ricochet sound.
    case impact(TemporaryEntityKind, origin: SIMD3<Float>)

    /// A rocket or grenade explosion: particles, a flash of light and a sound at `origin`.
    case explosion(origin: SIMD3<Float>)

    /// The tarbaby's explosion: a burst of particles at `origin` and its own sound.
    case tarbabyExplosion(origin: SIMD3<Float>)

    /// An explosion whose particles cycle through `colorLength` palette entries from `colorStart`.
    case coloredExplosion(origin: SIMD3<Float>, colorStart: Int, colorLength: Int)

    /// A beam of the given kind from `start` to `end`, owned by the entity numbered `entity`.
    ///
    /// A beam keeps its start at the player's view when the entity is the player.
    case beam(BeamKind, entity: Int, start: SIMD3<Float>, end: SIMD3<Float>)

    /// A splash of lava particles around `origin`.
    case lavaSplash(origin: SIMD3<Float>)

    /// A teleport's flash of particles around `origin`.
    case teleportSplash(origin: SIMD3<Float>)
}
