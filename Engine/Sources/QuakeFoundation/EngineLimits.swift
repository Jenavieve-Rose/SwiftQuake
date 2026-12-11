// SPDX-License-Identifier: GPL-2.0-or-later

/// Every hard cap of the engine with what happens when content reaches it (2.0 design, section 3: limits carry their
/// overflow behaviour, because WinQuake's behaviour at a full datagram or a full edge pool is part of parity).
///
/// `classic` holds WinQuake 1.09's values and `extended` vkQuake 1.37's. Each cap's site reads its capacity from
/// here; a test pins every classic value to the WinQuake constant it replaces.
public struct EngineLimits: Sendable, Equatable {
    /// What the engine does when a cap is reached.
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
    public struct Limit: Sendable, Equatable {
        public let capacity: Int
        public let overflow: Overflow

        public init(_ capacity: Int, _ overflow: Overflow) {
            self.capacity = capacity
            self.overflow = overflow
        }
    }

    // Server and QuakeC.
    /// `MAX_EDICTS`: entities, world included.
    public let entities: Limit
    /// `MAX_MODELS` and `MAX_SOUNDS`: precache slots.
    public let models: Limit
    public let sounds: Limit
    /// `MAX_STACK_DEPTH` and `LOCALSTACK_SIZE` in `pr_exec.c`.
    public let callDepth: Limit
    public let localStack: Limit
    /// `MAX_DATAGRAM`, `NET_MAXMESSAGE` and the sign-on buffer.
    public let datagram: Limit
    public let reliableMessage: Limit
    public let signon: Limit

    // Client.
    /// `MAX_EDICTS` on the client, `MAX_STATIC_ENTITIES` and `MAX_VISEDICTS`.
    public let clientEntities: Limit
    public let staticEntities: Limit
    public let visibleEntities: Limit
    /// `MAX_PARTICLES`, `MAX_DLIGHTS`, `MAX_BEAMS` and `MAX_CHANNELS`.
    public let particles: Limit
    public let dynamicLights: Limit
    public let beams: Limit
    public let soundChannels: Limit
    /// `MAX_TEMP_ENTITIES`: beam segments drawn in one frame.
    public let temporaryEntities: Limit
    /// `MAX_ENT_LEAFS`: the world leaves the server records an entity in, for visibility.
    public let entityLeaves: Limit

    // Software renderer.
    /// `NUMSTACKEDGES`, `NUMSTACKSURFACES` and the span pool of `r_edge.c`.
    public let edges: Limit
    public let surfaces: Limit
    public let spans: Limit
}

extension EngineLimits {
    /// WinQuake 1.09 (`quakedef.h`, `pr_exec.c`, `client.h`, `r_shared.h`, `r_part.c`, `sound.h`).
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

    /// vkQuake 1.37 (`quakedef.h`, `progs.h`, `net.h`, `client.h`, `r_part.c`, `q_sound.h`, `server.h`). Statics,
    /// visible entities and sign-on buffers are reallocated as they fill; the software renderer's pools grow for
    /// large maps from Phase 12.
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
