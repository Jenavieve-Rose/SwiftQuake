// SPDX-License-Identifier: GPL-2.0-or-later
// Message payloads from id Software's WinQuake cl_parse.c.
import QuakeFoundation

/// The fields an entity can carry: a baseline, a static entity, or a baseline with an update applied.
///
/// A server sends a full state with `svc_spawnbaseline` and `svc_spawnstatic`
/// (``ServerMessage/spawnBaseline(entity:_:)``, ``ServerMessage/spawnStatic(_:)``). Each frame it then sends
/// only what changed, as an ``EntityUpdate``, and ``EntityUpdate/applied(to:)`` turns the two into the
/// entity's current state. Decoding follows WinQuake's `CL_ParseBaseline` (`WinQuake/cl_parse.c`).
///
/// ```swift
/// var state = EntityState()
/// state.model = 12
/// state.origin = SIMD3(128, 64, 24)
/// ```
public struct EntityState: Sendable, Equatable {
    /// Index into the model precache list; 0 is no model.
    public var model = 0

    /// The index of the model's animation frame.
    public var frame = 0

    /// 0 for the normal colours, or 1 plus a player slot for that player's shirt and pants.
    public var colormap = 0

    /// The index of the model's skin.
    public var skin = 0

    /// The entity's light and particle effects, such as muzzle flashes.
    public var effects: EntityEffects = []

    /// The entity's position in the world, in world units.
    public var origin = SIMD3<Float>.zero

    /// The entity's pitch, yaw and roll, in degrees.
    public var angles = SIMD3<Float>.zero

    /// Creates a state with no model, no effects, and every other field zero.
    public init() {}
}

/// A compact entity update: only the flagged fields are present; the rest come from the entity's baseline.
///
/// The server sends one for each entity that changed, in a message whose command byte has the high bit set
/// (`CL_ParseUpdate` in `WinQuake/cl_parse.c`). Each optional property is `nil` when the update's
/// ``flags`` don't carry that field. The parser makes these; the client calls ``applied(to:)`` to combine
/// one with the entity's ``EntityState`` baseline.
///
/// ```swift
/// let baseline = baselines[update.entity]
/// entities[update.entity] = update.applied(to: baseline)
/// ```
public struct EntityUpdate: Sendable, Equatable {
    /// The entity's number.
    public var entity = 0

    /// The flags the update arrived with, always including `.signal`.
    public var flags: UpdateFlags = []

    /// The new model precache index, or `nil` when unchanged.
    public var model: Int?

    /// The new animation frame, or `nil` when unchanged.
    public var frame: Int?

    /// The new colormap value (see ``EntityState/colormap``), or `nil` when unchanged.
    public var colormap: Int?

    /// The new skin, or `nil` when unchanged.
    public var skin: Int?

    /// The new effects, or `nil` when unchanged.
    public var effects: EntityEffects?

    /// Each axis is present only when its origin flag is set.
    public var origin: [Float?] = [nil, nil, nil]
    /// Pitch, yaw, roll; each present only when its angle flag is set.
    public var angles: [Float?] = [nil, nil, nil]

    /// Creates an update for entity 0 that carries no fields.
    public init() {}

    /// Returns the entity's state after this update, with absent fields taken from `baseline`.
    ///
    /// - Parameter baseline: The state the entity had before the update.
    /// - Returns: A copy of `baseline` with every field the update carries replaced.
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
///
/// The server sends one whenever a level loads. It names the models and sounds the level uses, in the
/// order the client must precache them, because later messages refer to them by index (`CL_ParseServerInfo`
/// in `WinQuake/cl_parse.c`). ``ServerMessageParser`` checks the protocol number, the client count and the
/// size of the lists.
///
/// ```swift
/// if case .serverInfo(let info) = element.message {
///     let worldPath = info.modelNames[1]
/// }
/// ```
public struct ServerInfo: Sendable, Equatable {
    /// The number of player slots the server has, from 1 to ``ServerMessageParser/maximumClients``.
    public var maximumClients = 1

    /// The game type the server reports: 0 for cooperative, 1 for deathmatch.
    public var gameType = 0

    /// The level's title, as shown on the loading screen.
    public var levelName = ""

    /// Model paths; slot 0 is empty, slot 1 is the world `.bsp`.
    public var modelNames: [String] = [""]
    /// Sound paths relative to `sound/`; slot 0 is empty.
    public var soundNames: [String] = [""]
}

/// `svc_clientdata`: the view entity's player state, sent every frame.
///
/// A flags word says which of the optional fields follow; a field that is absent keeps the default shown
/// here, as in `CL_ParseClientdata` (`WinQuake/cl_parse.c`). Health, ammunition and the active weapon are
/// always sent. The client copies the values into its statistics and view state.
///
/// ```swift
/// if case .clientData(let data) = element.message {
///     let isDead = data.health <= 0
/// }
/// ```
public struct ClientData: Sendable, Equatable {
    /// The height of the eyes above the player's origin, in world units; 22 when not sent.
    public var viewHeight: Float = 22

    /// The pitch the view settles to on a slope, in degrees; 0 when not sent.
    public var idealPitch: Float = 0

    /// The view kick from damage or a weapon, as pitch, yaw and roll in degrees.
    public var punchAngles = SIMD3<Float>.zero

    /// The player's velocity in world units per second, in steps of 16 because the wire holds a signed
    /// byte that is multiplied by 16.
    public var velocity = SIMD3<Float>.zero

    /// The weapons, keys and powerups the player carries.
    public var items: ItemFlags = []

    /// A Boolean value that indicates whether the player is standing on the ground.
    public var isOnGround = false

    /// A Boolean value that indicates whether the player is in water.
    public var isInWater = false

    /// The animation frame of the weapon model; 0 when not sent.
    public var weaponFrame = 0

    /// The player's armour value; 0 when not sent.
    public var armor = 0

    /// The weapon's model precache index, or 0 for none.
    public var weaponModel = 0
    /// The player's health; zero or less when dead.
    public var health = 0

    /// The ammunition the active weapon uses.
    public var ammo = 0

    /// Shells, nails, rockets and cells.
    public var ammoCounts = [0, 0, 0, 0]

    /// The active weapon's value, as the server sends it.
    public var activeWeapon = 0
}

/// A sound started at a point and attached to an entity's channel.
///
/// The server sends one for each sound an entity plays (`CL_ParseStartSoundPacket` in
/// `WinQuake/cl_parse.c`). Volume and attenuation are optional on the wire and default to full volume and
/// an attenuation of 1.
///
/// ```swift
/// if case .sound(let start) = element.message {
///     play(soundNames[start.sound], at: start.origin, volume: start.volume)
/// }
/// ```
public struct SoundStart: Sendable, Equatable {
    /// The entity that makes the sound.
    public var entity = 0

    /// The entity's sound channel, from 0 to 7.
    public var channel = 0

    /// The sound's index in the level's ``ServerInfo/soundNames``.
    public var sound = 0

    /// Where the sound starts, in world units.
    public var origin = SIMD3<Float>.zero

    /// How loud the sound is, from 0 to 255.
    public var volume = 255

    /// How quickly the sound fades with distance: 0 plays everywhere at full volume, and larger values fade
    /// sooner.
    ///
    /// The wire sends it in 64ths.
    public var attenuation: Float = 1
}

/// One decoded server-to-client message.
///
/// There is one case for each `svc_` command in WinQuake's `CL_ParseServerMessage`
/// (`WinQuake/cl_parse.c`), plus ``entityUpdate(_:)`` for the compact entity updates whose command byte
/// has the high bit set. ``ServerMessageParser`` decodes the bytes and checks what the bytes alone can
/// show; the client applies each message to its own state.
///
/// ```swift
/// var parser = ServerMessageParser(datagram)
/// while !parser.isAtEnd {
///     switch try parser.next().message {
///     case .print(let text): console.print(text)
///     case .disconnect: return
///     default: break
///     }
/// }
/// ```
public enum ServerMessage: Sendable, Equatable {
    /// `svc_nop`: does nothing; a server sends it to keep a connection alive.
    case nop

    /// `svc_disconnect`: the server ends the connection.
    case disconnect

    /// `svc_updatestat`: sets one of the player's statistics (see ``ClientStats``) to `value`.
    case updateStat(index: Int, value: Int)

    /// `svc_version`: the protocol number the server uses, which the parser has checked is 15.
    case version(Int)

    /// `svc_setview`: the entity whose eyes the player sees through.
    case setView(entity: Int)

    /// `svc_sound`: a sound starts playing.
    case sound(SoundStart)

    /// `svc_time`: the server's time in seconds when it sent the datagram.
    case time(Float)

    /// `svc_print`: text for the console.
    case print(String)

    /// `svc_stufftext`: text the client runs as console commands.
    case stuffText(String)

    /// `svc_setangle`: forces the view's pitch, yaw and roll, in degrees.
    case setAngle(SIMD3<Float>)

    /// `svc_serverinfo`: a level is starting.
    case serverInfo(ServerInfo)

    /// `svc_lightstyle`: sets light style `index` to a brightness pattern, one letter per frame.
    case lightStyle(index: Int, pattern: String)

    /// `svc_updatename`: a player's name.
    case updateName(player: Int, name: String)

    /// `svc_updatefrags`: a player's score.
    case updateFrags(player: Int, frags: Int)

    /// `svc_clientdata`: the view entity's player state.
    case clientData(ClientData)

    /// `svc_stopsound`: stops whatever sound plays on `channel` of `entity`.
    case stopSound(entity: Int, channel: Int)

    /// `svc_updatecolors`: a player's shirt and trouser colours, packed into one number.
    case updateColors(player: Int, colors: Int)

    /// `svc_particle`: a burst of particles.
    ///
    /// `direction` is the particles' velocity scale. `count` is the number of particles; 255 on the wire
    /// is a rocket explosion and arrives as 1024. `color` is the first palette index of the colour range.
    case particle(origin: SIMD3<Float>, direction: SIMD3<Float>, count: Int, color: Int)

    /// `svc_damage`: the player was hurt, with the armour and blood the hit cost and where it came from.
    case damage(armor: Int, blood: Int, from: SIMD3<Float>)

    /// `svc_spawnstatic`: an entity that never changes, such as a torch.
    case spawnStatic(EntityState)

    /// `svc_spawnbaseline`: the baseline that later updates of `entity` are applied to.
    case spawnBaseline(entity: Int, EntityState)

    /// `svc_temp_entity`: a short-lived effect, such as an explosion or a lightning beam.
    case temporaryEntity(TemporaryEntity)

    /// `svc_setpause`: pauses the game when `true`, resumes it when `false`.
    case setPause(Bool)

    /// `svc_signonnum`: the server's step in the sign-on sequence.
    case signOnNumber(Int)

    /// `svc_centerprint`: text shown in the middle of the screen.
    case centerPrint(String)

    /// `svc_killedmonster`: counts one more monster killed.
    case killedMonster

    /// `svc_foundsecret`: counts one more secret found.
    case foundSecret

    /// `svc_spawnstaticsound`: a sound that loops at a fixed place, such as a humming machine.
    ///
    /// `volume` is 0 to 255 and `attenuation` is already divided down from the wire's 64ths.
    case spawnStaticSound(origin: SIMD3<Float>, sound: Int, volume: Int, attenuation: Float)

    /// `svc_intermission`: the level is over and the intermission screen starts.
    case intermission

    /// `svc_finale`: the episode ends, with the text to show.
    case finale(String)

    /// `svc_cdtrack`: plays CD track `track`, then `loop` when it ends.
    case cdTrack(track: Int, loop: Int)

    /// `svc_sellscreen`: shows the screen that sells the full game.
    case sellScreen

    /// `svc_cutscene`: a cut scene starts, with the text to show.
    case cutscene(String)

    /// The re-release's `svc_achievement`: an achievement's name, ignored.
    case achievement(String)

    /// A compact entity update, from a command byte with the high bit set.
    case entityUpdate(EntityUpdate)
}
