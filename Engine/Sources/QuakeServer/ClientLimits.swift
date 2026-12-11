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
struct ClientLimits: Sendable, Equatable {
    var models: Int
    var sounds: Int
    var entities: Int
    var reliableMessage: Int
    var unreliableMessage: Int

    /// `PROTOCOL_NETQUAKE`. vkQuake allows 2,048 entities only with FTE extensions on and the ProQuake angle
    /// hack, and the harness and the classic protocol have the extensions off.
    static func protocolFifteen(isLocal: Bool) -> ClientLimits {
        ClientLimits(
            models: 256, sounds: 256, entities: 600, reliableMessage: QuakeProtocol.maximumMessage,
            unreliableMessage: isLocal ? QuakeProtocol.maximumMessage : QuakeProtocol.maximumDatagram)
    }

    /// WinQuake's fixed sizes: every precache and entity, 1,024-byte datagrams.
    static let classic = ClientLimits(
        models: .max, sounds: .max, entities: .max, reliableMessage: QuakeProtocol.maximumMessage,
        unreliableMessage: QuakeProtocol.maximumDatagram)

    /// vkQuake's retry when the server info does not fit: halve the sounds first, then whichever list is longer,
    /// while more than 64 models are sent.
    mutating func shrinkPrecaches() -> Bool {
        guard models > 64 else { return false }
        if models > sounds { models /= 2 } else { sounds /= 2 }
        return true
    }
}

extension ServerRuntime {
    /// The limits the frame's shared datagram keeps to: the tightest of the clients in the game. vkQuake writes
    /// sounds into each client's own datagram; with one player the two are the same.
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
