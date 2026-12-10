// SPDX-License-Identifier: GPL-2.0-or-later
// The client's view of the game, after WinQuake's client_state_t (client.h). Everything here is cleared when
// a new level starts, as `CL_ClearState` clears `cl`.

import QuakeFoundation

/// What the screen shows instead of play when a level ends.
public enum IntermissionKind: Int, Sendable, Codable {
    /// The level-completed scoreboard.
    case scoreboard = 1
    /// The end-of-episode text.
    case finale = 2
    /// A scripted scene with centred text.
    case cutscene = 3
}

/// One player's scoreboard row.
public struct PlayerScore: Sendable, Equatable, Codable {
    public var name = ""
    public var frags = 0
    /// Shirt colour in the high four bits, pants in the low four.
    public var colors = 0

    public init() {}
}

/// A tint blended over the palette (`cshift_t`).
public struct ColorShift: Sendable, Equatable, Codable {
    public var color: SIMD3<Int>
    /// How strongly the colour replaces the palette, out of 256.
    public var percent: Int

    public static let none = ColorShift(color: .zero, percent: 0)
}

/// The four palette tints in the order WinQuake blends them (`CSHIFT_*`).
public enum ColorShiftChannel: Int, Sendable, CaseIterable {
    case contents = 0
    case damage = 1
    case bonus = 2
    case powerup = 3
}

/// A sound the client was told to start or stop this frame, for the mixer.
public enum SoundEvent: Sendable, Equatable {
    case start(SoundStart)
    /// A sound the client starts itself, such as a ricochet; named by path because it is not precached.
    case local(path: String, origin: SIMD3<Float>)
    case stop(entity: Int, channel: Int)
}

/// An entity the server placed once and never updates, such as a torch, with the world leaves it touches.
public struct StaticEntity: Sendable, Equatable {
    public var pose: EntityPose
    /// The non-solid world leaves its bounding box reaches, found when it is spawned (`R_AddEfrags`).
    public var leaves: [Int]
}

/// A looping sound fixed in the world.
public struct StaticSound: Sendable, Equatable {
    public var origin: SIMD3<Float>
    public var sound: Int
    public var volume: Int
    public var attenuation: Float
}

/// The client's state for one level.
struct ClientState: Sendable {
    static let maximumStaticEntities = EngineProfile.classic.limits.staticEntities.capacity

    var world: ClientWorld?
    var maximumClients = 1
    var gameType = 0
    var scores: [PlayerScore] = [PlayerScore()]

    /// Server entities by number; grows as higher numbers arrive (`cl.num_entities`).
    var entities: [ClientEntity] = []
    var staticEntities: [StaticEntity] = []
    var viewEntity = 0

    var stats = ClientStats()
    var items: ItemFlags = []
    var itemPickupTimes = [Double](repeating: 0, count: ItemFlags.bitCount)
    var lightStyles = [String](repeating: "", count: ServerMessageParser.lightStyleCount)

    /// Server time of the newest message and of the one before (`cl.mtime`).
    var serverTime: Double = 0
    var previousServerTime: Double = 0
    /// Client time, interpolated between the two server times (`cl.time`, `cl.oldtime`).
    var time: Double = 0
    var oldTime: Double = 0

    var viewAngles = SIMD3<Float>.zero
    /// The view angles of the newest demo record and the one before (`cl.mviewangles`).
    var latestRecordedAngles = SIMD3<Float>.zero
    var previousRecordedAngles = SIMD3<Float>.zero
    /// The player's velocity from the newest message and the one before (`cl.mvelocity`).
    var latestVelocity = SIMD3<Float>.zero
    var previousVelocity = SIMD3<Float>.zero
    /// The velocity interpolated between them for this frame (`cl.velocity`).
    var velocity = SIMD3<Float>.zero
    var punchAngles = SIMD3<Float>.zero
    var viewHeight: Float = 0
    var idealPitch: Float = 0
    /// Pitch drift toward `idealPitch` (`cl.pitchvel`, `cl.driftmove`, `cl.nodrift`, `cl.laststop`).
    var pitchVelocity: Float = 0
    var driftMove: Float = 0
    var isDriftStopped = false
    var lastDriftStop: Double = 0
    /// The forward speed of the last move sent (`cl.cmd.forwardmove`).
    var lastForwardMove: Float = 0
    /// Moves built this level; the first two are not sent (`cl.movemessages`).
    var moveMessageCount = 0
    var isOnGround = false
    var isInWater = false
    var isPaused = false

    var intermission: IntermissionKind?
    var completedTime: Double = 0
    var centerText = ""
    var centerPrintTime: Double = 0
    var showsSellScreen = false
    var cdTrack = 0
    var loopTrack = 0
    /// When the status bar face last flinched.
    var faceFlinchTime: Double = 0
    var colorShifts = [ColorShift](repeating: .none, count: ColorShiftChannel.allCases.count)

    var sounds: [SoundEvent] = []
    var staticSounds: [StaticSound] = []
    /// Console output received this level, newest last.
    var printedText: [String] = []
    var printedCount = 0

    subscript(shift channel: ColorShiftChannel) -> ColorShift {
        get { colorShifts[channel.rawValue] }
        set { colorShifts[channel.rawValue] = newValue }
    }
}
