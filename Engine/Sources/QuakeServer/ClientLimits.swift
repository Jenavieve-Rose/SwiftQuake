// SPDX-License-Identifier: GPL-2.0-or-later
// Follows vkQuake 1.37's sv_main.c (the limits SV_SendServerinfo sets for each client, and its retry with fewer
// precaches when the server info overflows) for protocol 15.
import QuakeFoundation

/// What one client can take, as vkQuake judges it from the protocol (`limit_models`, `limit_sounds`,
/// `limit_entities`, `limit_reliable` and `limit_unreliable`).
///
/// The classic profile uses WinQuake's fixed sizes and never consults these. Under the extended profile a protocol
/// 15 client gets the limits of the engine that defined that protocol, except that a local client may take
/// unreliable messages as large as reliable ones.
///
/// Each ``ClientSlot`` holds one value, set when the client connects. ``protocolFifteen(isLocal:)`` gives the
/// limits for a new client, ``shrinkPrecaches()`` trims them when the server info won't fit, and
/// ``ServerRuntime/broadcastLimits`` combines the clients' limits for messages sent to everyone.
///
/// ```swift
/// var limits = ClientLimits.protocolFifteen(isLocal: true)
/// while limits.shrinkPrecaches() {}  // Afterwards `limits.models` is 64 or less.
/// ```
struct ClientLimits: Sendable, Equatable {
    /// The most model precaches the client accepts.
    var models: Int

    /// The most sound precaches the client accepts.
    var sounds: Int

    /// The number of entity slots the client has: the server sends no update for an entity whose number is
    /// this or higher.
    var entities: Int

    /// The size in bytes of the client's reliable message buffer.
    var reliableMessage: Int

    /// The size in bytes of the largest unreliable message (datagram) sent to the client.
    var unreliableMessage: Int

    /// Returns the limits of a protocol 15 (`PROTOCOL_NETQUAKE`) client.
    ///
    /// vkQuake allows 2,048 entities only with FTE extensions on and the ProQuake angle hack, and the harness
    /// and the classic protocol have the extensions off, so the entity limit is 600.
    ///
    /// - Parameter isLocal: Whether the client is the loopback connection, which may take unreliable messages
    ///   as large as reliable ones.
    /// - Returns: The limits for that client.
    static func protocolFifteen(isLocal: Bool) -> ClientLimits {
        ClientLimits(
            models: 256, sounds: 256, entities: 600, reliableMessage: QuakeProtocol.maximumMessage,
            unreliableMessage: isLocal ? QuakeProtocol.maximumMessage : QuakeProtocol.maximumDatagram)
    }

    /// WinQuake's fixed sizes: no precache or entity limit of its own, and the classic message and datagram sizes.
    static let classic = ClientLimits(
        models: .max, sounds: .max, entities: .max, reliableMessage: QuakeProtocol.maximumMessage,
        unreliableMessage: QuakeProtocol.maximumDatagram)

    /// Halves a precache limit, as vkQuake does when the server info doesn't fit; returns `false` once there is
    /// nothing left to shrink.
    ///
    /// The model limit is halved when it is larger than the sound limit, otherwise the sound limit is. Nothing
    /// changes once the model limit is 64 or less.
    ///
    /// - Returns: `true` if a limit was reduced and the caller should try again; otherwise, `false`.
    mutating func shrinkPrecaches() -> Bool {
        guard models > 64 else { return false }
        if models > sounds { models /= 2 } else { sounds /= 2 }
        return true
    }
}

extension ServerRuntime {
    /// The limits the frame's shared datagram keeps to: the tightest of the clients in the game.
    ///
    /// vkQuake writes sounds into each client's own datagram; with one player the two are the same. With no
    /// active client the result is ``ClientLimits/classic``.
    var broadcastLimits: ClientLimits {
        let active = clients.filter(\.isActive).map(\.limits)
        guard let first = active.first else { return .classic }
        return active.dropFirst().reduce(first) { tightest, limits in
            ClientLimits(
                models: min(tightest.models, limits.models), sounds: min(tightest.sounds, limits.sounds),
                entities: min(tightest.entities, limits.entities),
                reliableMessage: min(tightest.reliableMessage, limits.reliableMessage),
                unreliableMessage: min(tightest.unreliableMessage, limits.unreliableMessage))
        }
    }
}
