// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeAssets

/// What the status bar, scoreboard and centred text need to draw one frame.
///
/// The client copies these values out of its state each frame (see ``GameClient/hudState()``), and the host
/// fills in ``screen`` and ``teamPlay``. Times are client time in seconds (`cl.time`), so a renderer
/// compares them with ``time`` to animate a flash or fade a message. The renderers read the player's
/// numbers (``stats``, ``items``), the scoreboard (``scores``), the end-of-level screens (``intermission``,
/// ``completedTime``, ``centerText``) and the console (``consoleHeight``, ``printedText``) from here.
///
/// ```swift
/// if let kind = frame.hud.intermission, kind == .scoreboard { drawScoreboard(frame.hud.scores) }
/// ```
public struct HUDState: Sendable, Equatable {
    /// The client's time, in seconds, when the frame was made (`cl.time`).
    public var time: Double

    /// The player's statistics, such as health, armour and ammo.
    public var stats: ClientStats

    /// The weapons, keys and powerups the player carries.
    public var items: ItemFlags

    /// When each item bit was last picked up, for the status bar's flash.
    public var itemPickupTimes: [Double]
    /// The client time at which the status bar's face last flinched.
    public var faceFlinchTime: Double

    /// The scoreboard rows, one for each client slot of the level.
    public var scores: [PlayerScore]

    /// The game type the server reported when the level loaded; 0 is cooperative and others are deathmatch.
    public var gameType: Int

    /// The level's name, or an empty string when no level is loaded.
    public var levelName: String

    /// The end-of-level screen the server asked for, or `nil` during play.
    public var intermission: IntermissionKind?

    /// The client time at which the level ended.
    public var completedTime: Double

    /// The centre-print text, such as a pickup message or the finale's text.
    public var centerText: String

    /// The client time at which ``centerText`` was set, from which its fade-out is timed.
    public var centerPrintTime: Double

    /// A Boolean value that indicates whether the server has paused the game.
    public var isPaused: Bool

    /// A Boolean value that indicates whether the shareware sell screen is showing.
    public var showsSellScreen: Bool

    /// How far down the console reaches, out of 200 lines.
    public var consoleHeight: Float
    /// Recent console output, oldest first.
    public var printedText: [String]
    /// How many texts have been printed since the client started, so a reader can tell which are new.
    public var printedCount: Int
    /// The entity the camera follows: the local player's edict number.
    public var viewEntity: Int
    /// What the host draws over the game: the console's input line, the chat line and the menu.
    public var screen = ScreenInput()
    /// The mission pack being played, whose weapons and items the status bar draws.
    public var missionPack: MissionPack?
    /// `teamplay` on this machine: *Rogue*'s bar shows team colours behind the face for values 4 to 6.
    public var teamPlay: Float = 0
}

/// One finished client frame: an immutable snapshot that renderers and audio read without touching game state.
///
/// The client makes one at the end of each host frame (``GameClient/makeFrame(delta:pitchDrift:)``). It
/// holds everything a renderer needs to draw the level from the player's eyes (the ``camera``, the
/// ``potentiallyVisibleSet`` and the entities, lights and particles to draw), everything the mixer needs
/// (``sounds``, ``staticSounds`` and the CD tracks) and the 2D layer's state in ``hud``. A frame is a value:
/// the host can keep the last two and draw between them with ``drawn(since:fraction:turn:)``.
///
/// ```swift
/// if let frame = try client.makeFrame(delta: 0.014) {
///     renderer.renderView(frame)
///     for case .start(let sound) in frame.sounds { print(sound) }
/// }
/// ```
public struct RenderFrame: Sendable {
    /// The host frame that produced it.
    public let number: Int
    /// The level the frame shows, with its map and precached models and sounds.
    public let world: ClientWorld

    /// The view the frame is drawn from: the player's eye position and angles, and the field of view.
    public internal(set) var camera: Camera
    /// The pitch and yaw the mouse turned the view by in this frame.
    let mouseTurn: SIMD2<Float>
    /// The index of the map leaf that contains the camera.
    public internal(set) var viewLeaf: Int

    /// The leaves the camera can potentially see from ``viewLeaf``.
    public internal(set) var potentiallyVisibleSet: PotentiallyVisibleSet

    /// Every entity with a model, by number: the world, the player and the rest.
    public internal(set) var entities: [EntityPose]

    /// The first entity number of a beam segment, above every real entity at this level's limits.
    ///
    /// The client copies it from ``EffectsSystem/beamSegmentBase``. ``drawn(since:fraction:turn:)`` uses it to
    /// tell segments, whose roll is random every frame, from entities that turn smoothly.
    let beamSegmentBase: Int

    /// The moving entities and beam segments to draw, without the player (`cl_visedicts`).
    ///
    /// There are at most 256, or any number in a level under the extended profile (see
    /// ``GameClient/visibleEntityCapacity``).
    public internal(set) var visibleEntities: [EntityPose]
    /// The level's fixed decorations, such as torches, which the server created with `svc_spawnstatic`.
    ///
    /// These are all of them, whether or not the camera can see them.
    public let staticEntities: [StaticEntity]

    /// The weapon in front of the camera, if the player holds one.
    public internal(set) var viewWeapon: EntityPose?

    /// A Boolean value that indicates whether the weapon in the player's hands is drawn.
    ///
    /// It is hidden while the player is dead or invisible.
    public let drawsViewWeapon: Bool
    /// The dynamic lights shining this frame, such as muzzle flashes and explosions.
    public internal(set) var lights: [DynamicLight]

    /// The live particles, in their positions this frame.
    public internal(set) var particles: [Particle]

    /// How far each particle moved to get here from the frame before.
    let particleSteps: [SIMD3<Float>]
    /// The brightness of each of the 64 light styles this frame; 256 is normal.
    public let lightStyleValues: [Int]
    /// 256 RGB triples with the damage, bonus, contents and powerup tints applied.
    public var palette: [UInt8]
    /// How far between the last two server messages the entities were placed, 0 to 1.
    public let interpolationFraction: Float

    /// The 2D layer's state.
    ///
    /// The host adds its console line and menu before the frame is drawn.
    public var hud: HUDState
    /// The sounds to start or stop this frame.
    public let sounds: [SoundEvent]

    /// The level's looping sounds, which the server created with `svc_spawnstaticsound`.
    public let staticSounds: [StaticSound]

    /// The CD audio track the server asked for.
    public let cdTrack: Int

    /// The CD audio track the server asked to loop.
    public let loopTrack: Int
}

extension RenderFrame {
    /// Returns the level alone seen from `camera`, with no entities, weapon, lights or particles.
    ///
    /// This is for still pictures of a map, such as the renderer's fixture room, where the camera is placed
    /// by hand rather than by the view. The frame keeps this frame's world, light styles, palette, sounds
    /// and HUD, and its ``interpolationFraction`` is 1.
    ///
    /// ```swift
    /// renderer.renderView(try frame.level(seenFrom: camera))
    /// ```
    ///
    /// - Parameter camera: Where to look from.
    /// - Returns: A frame that draws only the level.
    /// - Throws: `MalformedDataError` when the map can't give the potentially visible set of the camera's
    ///   leaf.
    public func level(seenFrom camera: Camera) throws -> RenderFrame {
        let leaf = world.map.leafIndex(containing: camera.origin)
        return RenderFrame(
            number: number, world: world, camera: camera, mouseTurn: .zero, viewLeaf: leaf,
            potentiallyVisibleSet: try world.map.potentiallyVisibleSet(fromLeaf: leaf), entities: [],
            beamSegmentBase: beamSegmentBase, visibleEntities: [], staticEntities: [], viewWeapon: nil,
            drawsViewWeapon: false, lights: [],
            particles: [], particleSteps: [], lightStyleValues: lightStyleValues, palette: palette,
            interpolationFraction: 1, hud: hud,
            sounds: [], staticSounds: [], cdTrack: cdTrack, loopTrack: loopTrack)
    }
}
