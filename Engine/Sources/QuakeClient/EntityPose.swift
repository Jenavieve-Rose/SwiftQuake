// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeFoundation

/// Where an entity is and how it looks in one frame: what a renderer needs to draw it.
///
/// ``GameClient`` keeps one pose for every entity it tracks (see ``ClientEntity``). Each frame it moves the
/// pose to its interpolated place and copies the visible ones into the ``RenderFrame``, so a renderer reads
/// poses and never the client's own records. A pose with `model` 0 isn't drawn.
///
/// ```swift
/// var pose = EntityPose(id: 12)
/// pose.model = 3
/// pose.origin = SIMD3(128, -64, 24)
/// ```
public struct EntityPose: Sendable, Equatable, Codable {
    /// The entity number: 0 is the world, then server edicts.
    ///
    /// Static and temporary entities use numbers above `GameClient.maximumEntities`.
    public var id: Int
    /// The index into the frame's model list; 0 is no model.
    public var model = 0

    /// The animation frame of the model, as the server last sent it.
    public var frame = 0

    /// The index of the skin the model is drawn with.
    public var skin = 0

    /// The player whose shirt and trouser colours the model wears, or 0 for the model's own colours.
    ///
    /// Values from 1 up are player numbers plus one, as `colormap` is in WinQuake's `entity_t`.
    public var colormap = 0

    /// The effects the server asked for on this entity, such as muzzle flashes and glows.
    public var effects: EntityEffects = []

    /// The entity's position in the world, after interpolation.
    public var origin = SIMD3<Float>.zero

    /// The entity's pitch, yaw and roll in degrees, after interpolation.
    public var angles = SIMD3<Float>.zero

    /// The animation phase offset for models with random sync, in 0...1.
    public var syncBase: Float = 0

    /// Creates a pose with no model, at the origin.
    ///
    /// - Parameter id: The entity number; see ``id``.
    public init(id: Int) {
        self.id = id
    }

    /// Creates a pose from a server's description of an entity.
    ///
    /// Copies the model, frame, skin, colormap, effects, origin and angles. ``syncBase`` stays 0.
    ///
    /// - Parameters:
    ///   - id: The entity number; see ``id``.
    ///   - state: The state the server sent, such as a baseline.
    init(id: Int, state: EntityState) {
        self.id = id
        model = state.model
        frame = state.frame
        skin = state.skin
        colormap = state.colormap
        effects = state.effects
        origin = state.origin
        angles = state.angles
    }
}

/// A server entity as the client tracks it between messages (`entity_t` in WinQuake's render.h).
///
/// A server sends entity updates a few times a second, so the client keeps the last two positions it was told
/// about and draws the entity between them. Each update fills in ``latestOrigin``, ``latestAngles`` and the
/// fields of ``pose`` that don't blend; the relink step in `GameClient` then moves ``pose`` between the
/// previous and latest values.
///
/// ```swift
/// var entity = ClientEntity(id: 5)
/// entity.baseline = baseline
/// entity.forcesLink = true
/// ```
struct ClientEntity: Sendable {
    /// What the server said the entity looks like when it spawned; later updates only send what differs.
    var baseline = EntityState()

    /// How the entity is drawn this frame.
    var pose: EntityPose

    /// The origin from the most recent update.
    var latestOrigin = SIMD3<Float>.zero

    /// The origin from the update before the latest one.
    var previousOrigin = SIMD3<Float>.zero

    /// The angles from the most recent update.
    var latestAngles = SIMD3<Float>.zero

    /// The angles from the update before the latest one.
    var previousAngles = SIMD3<Float>.zero

    /// The server time of the message that last updated this entity.
    var messageTime: Double = 0
    /// A Boolean value that indicates whether the next relink snaps to the latest position instead of
    /// interpolating.
    var forcesLink = false

    /// Creates an entity with a default baseline and no model.
    ///
    /// - Parameter id: The entity number, which becomes the pose's ``EntityPose/id``.
    init(id: Int) {
        pose = EntityPose(id: id)
    }
}
