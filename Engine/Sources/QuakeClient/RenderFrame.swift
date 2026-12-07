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
}

/// One finished client frame: an immutable snapshot that renderers and audio read without touching game state.
public struct RenderFrame: Sendable {
    /// The host frame that produced it.
    public let number: Int
    public let world: ClientWorld
    public let camera: Camera
    public let viewLeaf: Int
    public let potentiallyVisibleSet: PotentiallyVisibleSet
    /// Every entity with a model, by number: the world, the player and the rest.
    public let entities: [EntityPose]
    /// Moving entities and beam segments to draw, at most 256 (`cl_visedicts`). The player is left out.
    public let visibleEntities: [EntityPose]
    public let staticEntities: [StaticEntity]
    /// The weapon in front of the camera, if the player holds one.
    public let viewWeapon: EntityPose?
    /// False when the weapon is hidden: the player is dead or invisible.
    public let drawsViewWeapon: Bool
    public let lights: [DynamicLight]
    public let particles: [Particle]
    /// The brightness of each of the 64 light styles this frame; 256 is normal.
    public let lightStyleValues: [Int]
    /// 256 RGB triples with the damage, bonus, contents and powerup tints applied.
    public let palette: [UInt8]
    /// How far between the last two server messages the entities were placed, 0 to 1.
    public let interpolationFraction: Float
    public let hud: HUDState
    public let sounds: [SoundEvent]
    public let staticSounds: [StaticSound]
    public let cdTrack: Int
    public let loopTrack: Int

    /// Static entities in a leaf the camera can potentially see.
    public var visibleStaticEntities: [StaticEntity] {
        staticEntities.filter { $0.leaves.contains(where: potentiallyVisibleSet.contains(leaf:)) }
    }
}
