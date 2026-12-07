// SPDX-License-Identifier: GPL-2.0-or-later
// Kinds and payloads from id Software's WinQuake protocol.h (TE_*) and cl_tent.c (CL_ParseTEnt).

/// The wire code of an `svc_temp_entity` message.
public enum TemporaryEntityKind: UInt8, Sendable, CaseIterable {
    case spike = 0
    case superSpike = 1
    case gunshot = 2
    case explosion = 3
    case tarbabyExplosion = 4
    case lightning1 = 5
    case lightning2 = 6
    case wizardSpike = 7
    case knightSpike = 8
    case lightning3 = 9
    case lavaSplash = 10
    case teleport = 11
    case coloredExplosion = 12
    case beam = 13
}

/// A beam drawn as a chain of model segments from an entity to an end point.
public enum BeamKind: Sendable, Equatable, CaseIterable {
    case lightning1, lightning2, lightning3, grapple

    /// The model each segment draws, from `CL_ParseTEnt`.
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
public enum TemporaryEntity: Sendable, Equatable {
    /// A spike, nail or bullet hitting a wall: a small puff of particles and, for spikes, a ricochet sound.
    case impact(TemporaryEntityKind, origin: SIMD3<Float>)
    case explosion(origin: SIMD3<Float>)
    case tarbabyExplosion(origin: SIMD3<Float>)
    /// An explosion whose particles cycle through `colorLength` palette entries from `colorStart`.
    case coloredExplosion(origin: SIMD3<Float>, colorStart: Int, colorLength: Int)
    case beam(BeamKind, entity: Int, start: SIMD3<Float>, end: SIMD3<Float>)
    case lavaSplash(origin: SIMD3<Float>)
    case teleportSplash(origin: SIMD3<Float>)
}
