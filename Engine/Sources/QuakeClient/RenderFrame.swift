// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeAssets

/// What the status bar, scoreboard and centred text need to draw one frame.
public struct HUDState: Sendable, Equatable {
    public var time: Double
    public var stats: ClientStats
    public var items: ItemFlags
    /// When each item bit was last picked up, for the status bar's flash.
    public var itemPickupTimes: [Double]
    public var faceFlinchTime: Double
    public var scores: [PlayerScore]
    public var gameType: Int
    public var levelName: String
    public var intermission: IntermissionKind?
    public var completedTime: Double
    public var centerText: String
    public var centerPrintTime: Double
    public var isPaused: Bool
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
public struct RenderFrame: Sendable {
    /// The host frame that produced it.
    public let number: Int
    public let world: ClientWorld
    public internal(set) var camera: Camera
    /// The pitch and yaw the mouse turned the view by in this frame.
    let mouseTurn: SIMD2<Float>
    public internal(set) var viewLeaf: Int
    public internal(set) var potentiallyVisibleSet: PotentiallyVisibleSet
    /// Every entity with a model, by number: the world, the player and the rest.
    public internal(set) var entities: [EntityPose]
    /// The first entity number of a beam segment, above every real entity at this level's limits.
    let beamSegmentBase: Int
    /// Moving entities and beam segments to draw, at most 256 (`cl_visedicts`). The player is left out.
    public internal(set) var visibleEntities: [EntityPose]
    public let staticEntities: [StaticEntity]
    /// The weapon in front of the camera, if the player holds one.
    public internal(set) var viewWeapon: EntityPose?
    /// False when the weapon is hidden: the player is dead or invisible.
    public let drawsViewWeapon: Bool
    public internal(set) var lights: [DynamicLight]
    public internal(set) var particles: [Particle]
    /// How far each particle moved to get here from the frame before.
    let particleSteps: [SIMD3<Float>]
    /// The brightness of each of the 64 light styles this frame; 256 is normal.
    public let lightStyleValues: [Int]
    /// 256 RGB triples with the damage, bonus, contents and powerup tints applied.
    public var palette: [UInt8]
    /// How far between the last two server messages the entities were placed, 0 to 1.
    public let interpolationFraction: Float
    /// The 2D layer's state. The host adds its console line and menu before the frame is drawn.
    public var hud: HUDState
    public let sounds: [SoundEvent]
    public let staticSounds: [StaticSound]
    public let cdTrack: Int
    public let loopTrack: Int

    /// Static entities in a leaf the camera can potentially see.
    public var visibleStaticEntities: [StaticEntity] {
        staticEntities.filter { $0.leaves.contains(where: potentiallyVisibleSet.contains(leaf:)) }
    }
}

extension RenderFrame {
    /// The level alone seen from `camera`: no entities, weapon, lights or particles. For still pictures of a
    /// map, such as the renderer's fixture room, where the camera is placed by hand rather than by the view.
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
