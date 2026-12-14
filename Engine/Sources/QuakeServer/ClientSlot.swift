// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake server.h (client_t) and quakedef.h (usercmd_t).
import QuakeFoundation
import QuakeNetworking
import QuakeVM

/// The movement a client asked for in its latest `clc_move` (`usercmd_t`).
///
/// The server reads one of these from every `clc_move` a client sends, and keeps the latest in the
/// client's slot. Each frame, the player's movement code (WinQuake's `SV_ClientThink`) turns the three
/// speeds into a wished-for velocity along the player's view axes. A client that hasn't spawned yet has
/// its command reset to no movement.
///
/// The speeds are in units per second and arrive as signed 16-bit whole numbers.
///
/// ```swift
/// let command = MoveCommand(forward: 200, side: -350, up: 0)
/// ```
public struct MoveCommand: Sendable, Equatable {
    /// The speed the player wants along the direction of view: positive is forward, negative is back.
    public var forward: Float = 0

    /// The speed the player wants sideways: positive is to the right, negative is to the left.
    public var side: Float = 0

    /// The speed the player wants vertically: positive is up, negative is down.
    ///
    /// Swimming uses it, and so does any movement out of water but walking, such as flying and no-clip.
    public var up: Float = 0

    /// Creates a command from three speeds in units per second.
    ///
    /// - Parameters:
    ///   - forward: The speed along the direction of view; negative is back.
    ///   - side: The speed to the right; negative is to the left.
    ///   - up: The speed upwards; negative is down.
    public init(forward: Float = 0, side: Float = 0, up: Float = 0) {
        self.forward = forward
        self.side = side
        self.up = up
    }
}

/// A player connection as the server sees it (`client_t`).
///
/// ``ServerRuntime`` makes one slot for each player the server can take when a level starts, and a level
/// change carries the slots over to the next level. The player in slot `n` is entity `n + 1`: the
/// entities after the world are reserved for the players.
///
/// A slot goes through three states. It is free until a connection arrives. Then ``isActive`` is set
/// and the client signs on: the server sends it the level's description while ``sendsSignon`` is set.
/// When the client sends `begin`, ``isSpawned`` is set and the client gets an update every frame. The
/// slot of a client that leaves is replaced with a fresh, free one.
///
/// Two members matter only under the extended profile, which signs clients on as vkQuake does:
/// ``prespawn`` spreads the level's description over several messages, and ``limits`` holds what the
/// client's protocol can take. Under the classic profile they stay `nil` and ``ClientLimits/classic``.
///
/// ```swift
/// guard let slot = runtime.clients.firstIndex(where: { !$0.isActive }) else {
///     throw .programError("Host_CheckForNewClients: no free clients")
/// }
/// try runtime.connectClient(slot, machine: &machine)
/// runtime.clients[slot].connection = connection
/// ```
struct ClientSlot: Sendable {
    /// A Boolean value that indicates whether a client is connected and the slot is in use.
    var isActive = false

    /// A Boolean value that indicates whether the client has sent `begin`.
    ///
    /// A spawned player is in the level, has its commands run, and gets an update every frame.
    var isSpawned = false

    /// A Boolean value that indicates whether a sign-on message is waiting to go out.
    ///
    /// The server sends reliable messages to a client that hasn't spawned only while this is set. It
    /// is cleared once the message has gone, or, while ``prespawn`` is in progress, once the last of its
    /// messages has. Without it, such a client gets only keepalives.
    var sendsSignon = false

    /// How far vkQuake's prespawn has gone for this client, or `nil` when none is in progress.
    ///
    /// Under the extended profile the client's `prespawn` command starts one, and the server sends a part of
    /// the level's description each time the client can take a message. It is `nil` again once the last part
    /// has gone or the player spawns. The classic profile never sets it, because WinQuake sends the whole
    /// description in one message.
    var prespawn: PrespawnProgress?

    /// What the client can take: precaches, entities and message sizes.
    ///
    /// The server sets it when it sends the server info. Under the classic profile that is always
    /// ``ClientLimits/classic``. Under the extended profile it is the limits of a protocol 15 client, with
    /// fewer precaches if the server info didn't fit otherwise.
    var limits = ClientLimits.classic

    /// The player's name, at most 15 characters, or `unconnected` until the client sends its own.
    var name = ""

    /// The player's shirt colour times 16, plus the trouser colour.
    ///
    /// Each colour is from 0 to 13. The trouser colour plus 1 is the player's `team`.
    var colors = 0

    /// The frag count the clients were last told the player has (`old_frags`).
    ///
    /// When the player entity's `frags` differs from this, the server sends everyone the new count.
    /// A freed slot holds -999,999, so the next player's count is always sent.
    var oldFrags: Int32 = 0

    /// The movement the client asked for in its latest `clc_move`.
    var command = MoveCommand()

    /// The reliable message being built for this client (`client->message`).
    ///
    /// It goes out, and is emptied, when the connection can take another reliable message.
    var message = NetworkMessageWriter()

    /// The values the player carries from the previous level, as QuakeC's `parm1` to `parm16`.
    ///
    /// QuakeC fills them for a new player (`SetNewParms`) and before a level change
    /// (`SetChangeParms`); a loaded game takes them from the save. The server copies them into the
    /// globals before it puts the player in the level.
    var spawnParameters = [Float](repeating: 0, count: ServerGlobals.spawnParameterCount)

    /// The connection the player uses (`netconnection`), or `nil` for a slot with no connection.
    var connection: ConnectionID?

    /// The real time, in seconds, when a reliable message or a keepalive last went to the player
    /// (`last_message`).
    var lastMessageTime: Double = 0

    /// The real time, in seconds, when the player connected.
    ///
    /// The answer to a player query reports how long the player has been connected from this.
    var connectTime: Double = 0
}
