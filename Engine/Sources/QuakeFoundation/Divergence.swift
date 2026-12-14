// SPDX-License-Identifier: GPL-2.0-or-later

/// A behaviour that WinQuake 1.09 and vkQuake 1.37 disagree on: one entry of `Docs/divergence-ledger.md`.
///
/// The classic profile always takes WinQuake's side. The extended profile takes vkQuake's side only where the owner
/// ruled that the difference affects whether a mod runs (`affectsModsRunning`, decision D-28); everywhere else it keeps
/// WinQuake's behaviour too. The raw value is the ledger entry's id, and `Reference/vkquake/ledger/<id>-*.patch`
/// reverts vkQuake to WinQuake for the calibration build, which must then equal WinQuake byte for byte.
///
/// Code that behaves differently between the profiles asks ``EngineProfile/follows(_:)`` about a case, or
/// ``EngineProfile/value(of:)`` for a numeric setting, instead of testing which profile is running.
/// ``winQuakeSource`` and ``vkQuakeSource`` say where each engine implements its side.
///
/// ```swift
/// if profile.follows(.entityReuse) {
///     // Reuse the first freed entity, as vkQuake does.
/// }
/// ```
public enum Divergence: String, CaseIterable, Sendable {
    /// `PF_random`: WinQuake returns `(r & 0x7fff) / 0x7fff`, so 0 and 1 are possible; vkQuake returns the centre of
    /// one of 32,768 bins, never 0 or 1.
    case randomRange = "L01"

    /// vkQuake appends its own field definitions (alpha, scale, colormod and others) to the progs' fields.
    case engineFieldDefinitions = "L02"

    /// vkQuake reads `maps/<name>@<crc>.ent` and `maps/<name>.ent` in place of the BSP's entity lump.
    case externalEntityFiles = "L03"

    /// WinQuake writes static entities and ambient sounds into the sign-on when QuakeC creates them; vkQuake queues
    /// them and sends them per client, grouped by kind.
    case signonStatics = "L04"

    /// vkQuake expands the absolute box of a rotated brush model to a sphere.
    case rotatedBrushBounds = "L05"

    /// vkQuake sizes an alias model from its real bounds, not WinQuake's fixed box (`sv_gameplayfix_setmodelrealbox`).
    case aliasModelBounds = "L06"

    /// vkQuake integrates gravity and friction as if at 72 Hz whatever the tick rate (`sv_analyticphysics`).
    case analyticPhysics = "L07"

    /// vkQuake lets grenades bounce down slopes (`sv_gameplayfix_bouncedownslopes`).
    case bounceDownSlopes = "L08"

    /// vkQuake keeps riders on pushers with its contact model (`sv_gameplayfix_elevators 3`).
    case elevatorContacts = "L09"

    /// vkQuake's pusher move tests only nearby entities, in a different order (`sv_fastpushmove`).
    case fastPushMove = "L10"

    /// vkQuake traces hulls with FTE's iterative trace instead of the recursive one (`sv_fte_recursivehullckeck`).
    case iterativeHullTrace = "L11"

    /// vkQuake runs by default (`cl_alwaysrun 1`).
    case alwaysRun = "L12"

    /// vkQuake measures distances to slanted planes in double precision.
    case doublePrecisionPlanes = "L13"

    /// vkQuake skips `SV_TryUnstick` when the progs use extensions.
    case extensionSkipsUnstick = "L14"

    /// `sv_aim`: WinQuake aims bullets at targets within 0.93 of the view; vkQuake turns that off with 1.
    case autoaim = "L15"

    /// vkQuake's scripted particle system draws from the game's random numbers every frame, even when it is off.
    case scriptedParticles = "L16"

    /// WinQuake drifts the view pitch towards the server's ideal pitch; vkQuake recentres it (`v_autopitch 0`).
    case autoPitch = "L17"

    /// vkQuake's loopback sends 16-bit view angles (the ProQuake angle hack); WinQuake sends bytes.
    case loopbackAngles = "L18"

    /// `MSG_WriteAngle`: WinQuake truncates the degrees to an integer before scaling; vkQuake rounds the scaled value.
    case angleRounding = "L19"

    /// WinQuake reuses the lowest-numbered free entity old enough; vkQuake reuses the first one freed.
    case entityReuse = "L20"

    /// One profile's side of a divergence.
    ///
    /// ``value(in:)`` returns one of these. A divergence that is a switch gives ``winQuake`` or ``vkQuake``; one
    /// where the engines differ only in a setting's default gives ``number(_:)``.
    ///
    /// ```swift
    /// if case .number(let cone) = Divergence.autoaim.value(in: .classic) { /* 0.93 */ }
    /// ```
    public enum Value: Sendable, Equatable {
        /// WinQuake's behaviour.
        case winQuake

        /// vkQuake's behaviour.
        case vkQuake

        /// A numeric setting, where the two engines differ only in a default.
        case number(Float)
    }

    /// The ledger entry's id, `L01` and so on.
    public var ledgerID: String { rawValue }

    /// A Boolean value that indicates whether vkQuake's side matters to a mod running, so the extended
    /// profile takes it (owner ruling, D-28).
    ///
    /// The rest change only feel or the last bits of a result, and both profiles keep WinQuake's behaviour for them.
    public var affectsModsRunning: Bool {
        switch self {
        case .randomRange, .analyticPhysics, .bounceDownSlopes, .alwaysRun, .autoaim, .autoPitch, .loopbackAngles,
            .angleRounding:
            false
        default: true
        }
    }

    /// Returns how `profile` resolves this divergence.
    ///
    /// Classic follows WinQuake; extended follows vkQuake only where ``affectsModsRunning``. ``autoaim``
    /// is the exception that always gives `.number(0.93)`, WinQuake's `sv_aim` default, in both profiles.
    ///
    /// - Parameter profile: The profile to resolve for.
    /// - Returns: The profile's side of the divergence.
    public func value(in profile: EngineProfile) -> Value {
        let side: Value = profile == .extended && affectsModsRunning ? .vkQuake : .winQuake
        switch self {
        case .autoaim: return .number(0.93)
        default: return side
        }
    }
}
