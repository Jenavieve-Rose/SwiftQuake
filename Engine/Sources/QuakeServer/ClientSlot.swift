// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake server.h (client_t) and quakedef.h (usercmd_t).
import QuakeFoundation
import QuakeNetworking
import QuakeVM

/// The movement a client asked for in its latest `clc_move` (`usercmd_t`).
public struct MoveCommand: Sendable, Equatable {
    public var forward: Float = 0
    public var side: Float = 0
    public var up: Float = 0

    public init(forward: Float = 0, side: Float = 0, up: Float = 0) {
        self.forward = forward
        self.side = side
        self.up = up
    }
}

/// One player connection as the server sees it (`client_t`).
struct ClientSlot: Sendable {
    /// Connected; the slot is in use.
    var isActive = false
    /// Sent `begin`: the player is in the level and gets updates every frame.
    var isSpawned = false
    /// A sign-on message is waiting to go out, so it is sent even before the player spawns.
    var sendsSignon = false
    /// vkQuake's prespawn in progress, under the extended profile.
    var prespawn: PrespawnProgress?
    /// What the client can take, set with the server info.
    var limits = ClientLimits.classic
    var name = ""
    var colors = 0
    var oldFrags: Int32 = 0
    var command = MoveCommand()
    /// The reliable message being built for this client (`client->message`).
    var message = NetworkMessageWriter()
    var spawnParameters = [Float](repeating: 0, count: ServerGlobals.spawnParameterCount)
    /// The connection the player uses (`netconnection`).
    var connection: ConnectionID?
    /// When a reliable message or keepalive last went to the player, in real time (`last_message`).
    var lastMessageTime: Double = 0
    /// Seconds into the level the player connected, for `status` and the player query.
    var connectTime: Double = 0
}
