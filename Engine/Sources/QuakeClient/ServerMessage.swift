// SPDX-License-Identifier: GPL-2.0-or-later
// Message payloads from id Software's WinQuake cl_parse.c.
import QuakeFoundation

/// The fields an entity can carry: a baseline, a static entity, or a baseline with an update applied.
public struct EntityState: Sendable, Equatable {
    /// Index into the model precache list; 0 is no model.
    public var model = 0
    public var frame = 0
    /// 0 for the normal colours, or 1 plus a player slot for that player's shirt and pants.
    public var colormap = 0
    public var skin = 0
    public var effects: EntityEffects = []
    public var origin = SIMD3<Float>.zero
    public var angles = SIMD3<Float>.zero

    public init() {}
}

/// A compact entity update: only the flagged fields are present; the rest come from the entity's baseline.
public struct EntityUpdate: Sendable, Equatable {
    public var entity = 0
    public var flags: UpdateFlags = []
    public var model: Int?
    public var frame: Int?
    public var colormap: Int?
    public var skin: Int?
    public var effects: EntityEffects?
    /// Each axis is present only when its origin flag is set.
    public var origin: [Float?] = [nil, nil, nil]
    /// Pitch, yaw, roll; each present only when its angle flag is set.
    public var angles: [Float?] = [nil, nil, nil]

    public init() {}

    /// The entity's state after this update, with absent fields taken from `baseline`.
    public func applied(to baseline: EntityState) -> EntityState {
        var state = baseline
        state.model = model ?? baseline.model
        state.frame = frame ?? baseline.frame
        state.colormap = colormap ?? baseline.colormap
        state.skin = skin ?? baseline.skin
        state.effects = effects ?? baseline.effects
        for axis in 0..<3 {
            state.origin[axis] = origin[axis] ?? baseline.origin[axis]
            state.angles[axis] = angles[axis] ?? baseline.angles[axis]
        }
        return state
    }
}

/// `svc_serverinfo`: the start of a level.
public struct ServerInfo: Sendable, Equatable {
    public var maximumClients = 1
    public var gameType = 0
    public var levelName = ""
    /// Model paths; slot 0 is empty, slot 1 is the world `.bsp`.
    public var modelNames: [String] = [""]
    /// Sound paths relative to `sound/`; slot 0 is empty.
    public var soundNames: [String] = [""]
}

/// `svc_clientdata`: the view entity's player state, sent every frame.
public struct ClientData: Sendable, Equatable {
    public var viewHeight: Float = 22
    public var idealPitch: Float = 0
    public var punchAngles = SIMD3<Float>.zero
    public var velocity = SIMD3<Float>.zero
    public var items: ItemFlags = []
    public var isOnGround = false
    public var isInWater = false
    public var weaponFrame = 0
    public var armor = 0
    /// The weapon's model precache index, or 0 for none.
    public var weaponModel = 0
    public var health = 0
    public var ammo = 0
    /// Shells, nails, rockets and cells.
    public var ammoCounts = [0, 0, 0, 0]
    public var activeWeapon = 0
}

/// A sound started at a point and attached to an entity's channel.
public struct SoundStart: Sendable, Equatable {
    public var entity = 0
    public var channel = 0
    public var sound = 0
    public var origin = SIMD3<Float>.zero
    /// 0–255.
    public var volume = 255
    public var attenuation: Float = 1
}

/// One decoded server-to-client message.
public enum ServerMessage: Sendable, Equatable {
    case nop
    case disconnect
    case updateStat(index: Int, value: Int)
    case version(Int)
    case setView(entity: Int)
    case sound(SoundStart)
    case time(Float)
    case print(String)
    case stuffText(String)
    case setAngle(SIMD3<Float>)
    case serverInfo(ServerInfo)
    case lightStyle(index: Int, pattern: String)
    case updateName(player: Int, name: String)
    case updateFrags(player: Int, frags: Int)
    case clientData(ClientData)
    case stopSound(entity: Int, channel: Int)
    case updateColors(player: Int, colors: Int)
    case particle(origin: SIMD3<Float>, direction: SIMD3<Float>, count: Int, color: Int)
    case damage(armor: Int, blood: Int, from: SIMD3<Float>)
    case spawnStatic(EntityState)
    case spawnBaseline(entity: Int, EntityState)
    case temporaryEntity(TemporaryEntity)
    case setPause(Bool)
    case signOnNumber(Int)
    case centerPrint(String)
    case killedMonster
    case foundSecret
    case spawnStaticSound(origin: SIMD3<Float>, sound: Int, volume: Int, attenuation: Float)
    case intermission
    case finale(String)
    case cdTrack(track: Int, loop: Int)
    case sellScreen
    case cutscene(String)
    /// The re-release's `svc_achievement`: an achievement's name, ignored.
    case achievement(String)
    case entityUpdate(EntityUpdate)
}
