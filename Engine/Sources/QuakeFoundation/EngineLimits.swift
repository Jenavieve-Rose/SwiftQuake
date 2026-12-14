// SPDX-License-Identifier: GPL-2.0-or-later

/// Every hard cap of the engine with what happens when content reaches it (2.0 design, section 3: limits carry their
/// overflow behaviour, because WinQuake's behaviour at a full datagram or a full edge pool is part of parity).
///
/// `classic` holds WinQuake 1.09's values and `extended` vkQuake 1.37's. Each cap's site reads its capacity from
/// here; a test pins every classic value to the WinQuake constant it replaces. ``EngineProfile/limits`` gives the
/// set for a profile. Each property is a ``Limit``: the capacity, and the ``Overflow`` behaviour for when content
/// reaches it.
///
/// ```swift
/// let limits = EngineProfile.classic.limits
/// if count >= limits.dynamicLights.capacity, limits.dynamicLights.overflow == .replaceFirst {
///     // Reuse slot 0, as `CL_AllocDlight` does.
/// }
/// ```
public struct EngineLimits: Sendable, Equatable {
    /// What the engine does when a cap is reached.
    ///
    /// WinQuake's behaviour at a full datagram or a full edge pool is part of parity, so each cap names what
    /// happens at the limit. The cases use the engines' own error paths where they have one.
    ///
    /// ```swift
    /// let limit = EngineLimits.classic.datagram  // 1024 bytes, then `.truncate`.
    /// ```
    public enum Overflow: Sendable, Equatable {
        /// The level ends with a host error (`Host_Error`, `Sys_Error`).
        case hostError

        /// QuakeC stops with a run-time error (`PR_RunError`).
        case programError

        /// The client that overflowed is dropped from the server.
        case dropClient

        /// The rest is left out without a message: entities that do not fit a datagram or a frame.
        case truncate

        /// The new item is refused and a console line says so.
        case refuseWithMessage

        /// The new item silently replaces an existing one (`CL_AllocDlight` takes slot 0).
        case replaceFirst

        /// The capacity is only the initial allocation; storage grows.
        case grows
    }

    /// One cap: its size and its overflow behaviour.
    ///
    /// The capacity counts the cap's own items (entities, bytes, slots), as the C constant it replaces does.
    /// For a cap whose ``overflow`` is ``Overflow/grows``, it is only the starting allocation.
    ///
    /// ```swift
    /// let limit = EngineLimits.Limit(1024, .truncate)
    /// ```
    public struct Limit: Sendable, Equatable {
        /// The most items the cap holds, in the cap's own unit.
        public let capacity: Int

        /// What happens when content reaches ``capacity``.
        public let overflow: Overflow

        /// Creates a cap.
        ///
        /// - Parameters:
        ///   - capacity: The most items the cap holds.
        ///   - overflow: What happens when content reaches `capacity`.
        public init(_ capacity: Int, _ overflow: Overflow) {
            self.capacity = capacity
            self.overflow = overflow
        }
    }

    /// The entities, world included (`MAX_EDICTS`).
    public let entities: Limit

    /// The model precache slots (`MAX_MODELS`).
    public let models: Limit

    /// The sound precache slots (`MAX_SOUNDS`).
    public let sounds: Limit

    /// The depth of QuakeC's call stack (`MAX_STACK_DEPTH` in `pr_exec.c`).
    public let callDepth: Limit

    /// The size of QuakeC's local variable stack, in values (`LOCALSTACK_SIZE` in `pr_exec.c`).
    public let localStack: Limit

    /// The size of an unreliable datagram, in bytes (`MAX_DATAGRAM`).
    public let datagram: Limit

    /// The size of a client's reliable message, in bytes (`NET_MAXMESSAGE`).
    public let reliableMessage: Limit

    /// The size of the sign-on buffer, in bytes.
    public let signon: Limit

    /// The entities the client keeps, world included (`MAX_EDICTS` on the client).
    public let clientEntities: Limit

    /// The static entities a level may create (`MAX_STATIC_ENTITIES`).
    public let staticEntities: Limit

    /// The entities the client draws in one frame (`MAX_VISEDICTS`).
    public let visibleEntities: Limit

    /// The particles alive at once (`MAX_PARTICLES`).
    public let particles: Limit

    /// The dynamic lights alive at once (`MAX_DLIGHTS`).
    public let dynamicLights: Limit

    /// The lightning beams alive at once (`MAX_BEAMS`).
    public let beams: Limit

    /// The sound channels playing at once (`MAX_CHANNELS`).
    public let soundChannels: Limit

    /// The beam segments drawn in one frame (`MAX_TEMP_ENTITIES`).
    public let temporaryEntities: Limit

    /// The world leaves the server records an entity in, for visibility (`MAX_ENT_LEAFS`).
    public let entityLeaves: Limit

    /// The edges the software renderer's edge pool holds (`NUMSTACKEDGES` in `r_edge.c`).
    public let edges: Limit

    /// The surfaces the software renderer's surface pool holds (`NUMSTACKSURFACES` in `r_edge.c`).
    public let surfaces: Limit

    /// The spans the software renderer's span pool holds (`r_edge.c`).
    public let spans: Limit
}

extension EngineLimits {
    /// WinQuake 1.09's caps (`quakedef.h`, `pr_exec.c`, `client.h`, `r_shared.h`, `r_part.c`, `sound.h`).
    ///
    /// Each value is pinned by a test to the WinQuake constant it replaces.
    public static let classic = EngineLimits(
        entities: Limit(600, .hostError),
        models: Limit(256, .programError),
        sounds: Limit(256, .programError),
        callDepth: Limit(32, .programError),
        localStack: Limit(2048, .programError),
        datagram: Limit(1024, .truncate),
        reliableMessage: Limit(8192, .dropClient),
        signon: Limit(8192, .hostError),
        clientEntities: Limit(600, .hostError),
        staticEntities: Limit(128, .hostError),
        visibleEntities: Limit(256, .truncate),
        particles: Limit(2048, .truncate),
        dynamicLights: Limit(32, .replaceFirst),
        beams: Limit(24, .refuseWithMessage),
        soundChannels: Limit(128, .refuseWithMessage),
        temporaryEntities: Limit(64, .truncate),
        entityLeaves: Limit(16, .truncate),
        edges: Limit(2400, .truncate),
        surfaces: Limit(800, .truncate),
        spans: Limit(3000, .truncate))

    /// vkQuake 1.37's caps (`quakedef.h`, `progs.h`, `net.h`, `client.h`, `r_part.c`, `q_sound.h`, `server.h`).
    ///
    /// Statics, visible entities and sign-on buffers are reallocated as they fill; the software renderer's
    /// pools grow for large maps from Phase 12.
    public static let extended = EngineLimits(
        entities: Limit(32000, .hostError),
        models: Limit(8192, .programError),
        sounds: Limit(2048, .programError),
        callDepth: Limit(1024, .programError),
        localStack: Limit(16384, .programError),
        datagram: Limit(64000, .truncate),
        reliableMessage: Limit(64000, .dropClient),
        signon: Limit(31500, .grows),
        clientEntities: Limit(32000, .hostError),
        staticEntities: Limit(128, .grows),
        visibleEntities: Limit(256, .grows),
        particles: Limit(16384, .truncate),
        dynamicLights: Limit(64, .replaceFirst),
        beams: Limit(32, .refuseWithMessage),
        soundChannels: Limit(1024, .refuseWithMessage),
        temporaryEntities: Limit(256, .truncate),
        entityLeaves: Limit(32, .truncate),
        edges: Limit(2400, .grows),
        surfaces: Limit(800, .grows),
        spans: Limit(3000, .grows))
}
