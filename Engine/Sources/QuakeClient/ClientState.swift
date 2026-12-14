// SPDX-License-Identifier: GPL-2.0-or-later
// The client's view of the game, after WinQuake's client_state_t (client.h). Everything here is cleared when
// a new level starts, as `CL_ClearState` clears `cl`.

import QuakeFoundation

/// What the screen shows instead of play when a level ends.
///
/// ``ClientState/intermission`` holds one of these from the server's `svc_intermission`, `svc_finale` or
/// `svc_cutscene` message until the next level starts. The raw value is the message's order in WinQuake's
/// `cl.intermission` (1, 2 or 3).
///
/// ```swift
/// if let kind = hud.intermission, kind == .scoreboard { drawScoreboard() }
/// ```
public enum IntermissionKind: Int, Sendable, Codable {
    /// The level-completed scoreboard.
    case scoreboard = 1

    /// The end-of-episode text.
    case finale = 2

    /// A scripted scene with centred text.
    case cutscene = 3
}

/// One player's scoreboard row.
///
/// ``ClientState/scores`` holds one for every client slot of the level. The server's name, frags and colour
/// updates fill them in, and the scoreboard and status bar read them.
///
/// ```swift
/// var score = PlayerScore()
/// score.name = "player"
/// score.colors = 4 << 4 | 11  // Shirt 4, pants 11.
/// ```
public struct PlayerScore: Sendable, Equatable, Codable {
    /// The player's name, empty until the server sends one.
    public var name = ""

    /// The player's frag count.
    public var frags = 0

    /// Shirt colour in the high four bits, pants in the low four.
    public var colors = 0

    /// Creates a row with no name, no frags and colours of 0.
    public init() {}
}

/// A tint blended over the palette (`cshift_t`).
///
/// The screen blends its four ``ColorShiftChannel`` tints, one per channel, over the whole view: for
/// instance blue under water, red when hurt and gold on a pickup.
///
/// ```swift
/// let flash = ColorShift(color: SIMD3(255, 0, 0), percent: 50)
/// ```
public struct ColorShift: Sendable, Equatable, Codable {
    /// The tint's red, green and blue, each from 0 to 255.
    public var color: SIMD3<Int>

    /// How strongly the colour replaces the palette, out of 256.
    public var percent: Int

    /// A tint that changes nothing.
    public static let none = ColorShift(color: .zero, percent: 0)
}

/// The four palette tints in the order WinQuake blends them (`CSHIFT_*`).
///
/// The raw value is the tint's index in ``ClientState/colorShifts``.
public enum ColorShiftChannel: Int, Sendable, CaseIterable {
    /// The tint of the contents of the leaf the camera is in, such as water or lava (`CSHIFT_CONTENTS`).
    case contents = 0

    /// The red flash when the player is hurt (`CSHIFT_DAMAGE`).
    case damage = 1

    /// The gold flash when the player picks something up (`CSHIFT_BONUS`).
    case bonus = 2

    /// The tint of a powerup the player carries, such as the quad (`CSHIFT_POWERUP`).
    case powerup = 3
}

/// A sound the client was told to start or stop this frame, for the mixer.
///
/// The client collects these in ``ClientState/sounds`` while it applies a frame's messages and clears the
/// list when the next frame's time advances. The audio side plays them from the frame snapshot.
public enum SoundEvent: Sendable, Equatable {
    /// A sound the server started, with the entity, channel, precache index, origin, volume and attenuation
    /// it named.
    case start(SoundStart)

    /// A sound the client starts itself, such as a ricochet; named by path because it is not precached.
    case local(path: String, origin: SIMD3<Float>)

    /// A request to silence whatever sound the entity is playing on the channel.
    case stop(entity: Int, channel: Int)
}

/// An entity the server placed once and never updates, such as a torch, with the world leaves it touches.
///
/// ``ClientState/staticEntities`` holds them for the level. A level may have up to
/// ``ClientState/maximumStaticEntities`` of them, or any number under the extended profile.
public struct StaticEntity: Sendable, Equatable {
    /// The entity's model, frame, position and angles.
    public var pose: EntityPose

    /// The non-solid world leaves its bounding box reaches, found when it is spawned (`R_AddEfrags`).
    public var leaves: [Int]
}

/// A looping sound fixed in the world.
///
/// The server sends one with `svc_spawnstaticsound` for each ambient sound, such as a torch's crackle. The
/// client keeps it for the whole level and the mixer plays it in a loop.
public struct StaticSound: Sendable, Equatable {
    /// Where the sound comes from, in world units.
    public var origin: SIMD3<Float>

    /// The sound's index in the level's precached sounds (``ClientWorld/sounds``).
    public var sound: Int

    /// How loud the sound is, from 0 to 255.
    public var volume: Int

    /// How quickly the sound fades with distance; larger fades sooner.
    public var attenuation: Float
}

/// The client's state for one level.
///
/// `GameClient` owns one and replaces it with a fresh value whenever a new level starts, as WinQuake's
/// `CL_ClearState` clears `cl`. The server-message handlers write to it; the frame snapshot and the HUD
/// read from it. The members fall into groups: the level and its players, the entities, the player's
/// statistics and inventory, the two clocks, the view and its movement, the end-of-level and text
/// displays, and the sounds and console text received this level.
///
/// ```swift
/// var state = ClientState()
/// state.stats[.health] = 100
/// state[shift: .damage] = ColorShift(color: SIMD3(255, 0, 0), percent: 40)
/// ```
struct ClientState: Sendable {
    /// The most static entities a level can have unless it runs under the extended profile.
    ///
    /// This is the classic profile's limit, WinQuake's `MAX_STATIC_ENTITIES` (`client.h`) of 128. The server's
    /// spawn message fails past it, as in WinQuake's `CL_ParseStatic`. Under the extended profile the list
    /// grows instead, as in vkQuake, and this value isn't used.
    static let maximumStaticEntities = EngineProfile.classic.limits.staticEntities.capacity

    /// The level the server described, or `nil` before `svc_serverinfo` arrives.
    var world: ClientWorld?

    /// The number of player slots the server has, from 1 for single player.
    var maximumClients = 1

    /// The game type the server reported in `svc_serverinfo`.
    var gameType = 0

    /// The scoreboard rows, one for each of ``maximumClients``.
    var scores: [PlayerScore] = [PlayerScore()]

    /// Server entities by number; grows as higher numbers arrive (`cl.num_entities`).
    var entities: [ClientEntity] = []

    /// The entities the server spawned once and never updates.
    ///
    /// The list stops at ``maximumStaticEntities``, except under the extended profile, where it keeps growing.
    var staticEntities: [StaticEntity] = []

    /// The number of the entity whose eyes the player looks through.
    var viewEntity = 0

    /// The player's statistics, such as health and ammo.
    var stats = ClientStats()

    /// The player's inventory bits from the newest `svc_clientdata`.
    var items: ItemFlags = []

    /// The client time at which each of the 32 item bits was last picked up, indexed by bit position.
    ///
    /// The status bar uses it to flash an item that was just gained.
    var itemPickupTimes = [Double](repeating: 0, count: ItemFlags.bitCount)

    /// The text of each light style's brightness pattern, indexed by style number.
    var lightStyles = [String](repeating: "", count: ServerMessageParser.lightStyleCount)

    /// Server time of the newest message and of the one before (`cl.mtime`).
    var serverTime: Double = 0

    /// The server time of the message before the newest.
    var previousServerTime: Double = 0

    /// Client time, interpolated between the two server times (`cl.time`, `cl.oldtime`).
    var time: Double = 0

    /// The client time before the latest frame's advance.
    var oldTime: Double = 0

    /// The direction the player looks, in degrees as pitch, yaw and roll.
    var viewAngles = SIMD3<Float>.zero

    /// The view angles of the newest demo record and the one before (`cl.mviewangles`).
    var latestRecordedAngles = SIMD3<Float>.zero

    /// The view angles of the demo record before the newest.
    var previousRecordedAngles = SIMD3<Float>.zero

    /// The player's velocity from the newest message and the one before (`cl.mvelocity`).
    var latestVelocity = SIMD3<Float>.zero

    /// The player's velocity from the message before the newest.
    var previousVelocity = SIMD3<Float>.zero

    /// The velocity interpolated between them for this frame (`cl.velocity`).
    var velocity = SIMD3<Float>.zero

    /// The kick the view has taken from damage or a weapon, as pitch, yaw and roll.
    var punchAngles = SIMD3<Float>.zero

    /// The height of the player's eyes above the player's origin, in world units.
    var viewHeight: Float = 0

    /// The pitch the view drifts toward when the player isn't looking up or down by hand.
    var idealPitch: Float = 0

    /// The speed at which the view drifts toward `idealPitch` (`cl.pitchvel`).
    var pitchVelocity: Float = 0

    /// How far the view has drifted since drifting last stopped (`cl.driftmove`).
    var driftMove: Float = 0

    /// A Boolean value that indicates whether pitch drift is held off (`cl.nodrift`).
    var isDriftStopped = false

    /// The client time at which drift was last stopped (`cl.laststop`).
    var lastDriftStop: Double = 0

    /// The forward speed of the last move sent (`cl.cmd.forwardmove`).
    var lastForwardMove: Float = 0

    /// Moves built this level; the first two are not sent (`cl.movemessages`).
    var moveMessageCount = 0

    /// A Boolean value that indicates whether the player is standing on the ground.
    var isOnGround = false

    /// A Boolean value that indicates whether the player is in water.
    var isInWater = false

    /// A Boolean value that indicates whether the server has paused the game.
    var isPaused = false

    /// What the screen shows because the level ended, or `nil` during play.
    var intermission: IntermissionKind?

    /// The client time at which the level ended.
    var completedTime: Double = 0

    /// The centre-print text on screen, such as a pickup message or the finale's text.
    var centerText = ""

    /// The client time at which `centerText` was set.
    var centerPrintTime: Double = 0

    /// A Boolean value that indicates whether the shareware sell screen is showing (`svc_sellscreen`).
    var showsSellScreen = false

    /// The CD audio track the server asked for.
    var cdTrack = 0

    /// The CD audio track the server asked to loop.
    var loopTrack = 0

    /// When the status bar face last flinched.
    var faceFlinchTime: Double = 0

    /// The four palette tints, indexed by ``ColorShiftChannel`` raw value.
    var colorShifts = [ColorShift](repeating: .none, count: ColorShiftChannel.allCases.count)

    /// The sounds to start or stop this frame; cleared when the client's time advances.
    var sounds: [SoundEvent] = []

    /// The level's looping sounds.
    var staticSounds: [StaticSound] = []

    /// Console output received this level, newest last.
    var printedText: [String] = []

    /// The number of console lines received this level, which keeps counting after `printedText` drops old ones.
    var printedCount = 0

    /// Accesses the tint of one palette channel.
    ///
    /// - Parameter channel: The channel whose tint to read or set.
    /// - Returns: The channel's current tint.
    subscript(shift channel: ColorShiftChannel) -> ColorShift {
        get { colorShifts[channel.rawValue] }
        set { colorShifts[channel.rawValue] = newValue }
    }
}
