// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeFoundation

/// Where an entity is and how it looks in one frame: what a renderer needs to draw it.
public struct EntityPose: Sendable, Equatable, Codable {
    /// The entity number: 0 is the world, then server edicts. Static and temporary entities use numbers above
    /// `GameClient.maximumEntities`.
    public var id: Int
    /// Index into the frame's model list; 0 is no model.
    public var model = 0
    public var frame = 0
    public var skin = 0
    public var colormap = 0
    public var effects: EntityEffects = []
    public var origin = SIMD3<Float>.zero
    public var angles = SIMD3<Float>.zero
    /// The animation phase offset for models with random sync, in 0...1.
    public var syncBase: Float = 0

    public init(id: Int) {
        self.id = id
    }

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
struct ClientEntity: Sendable {
    var baseline = EntityState()
    var pose: EntityPose
    /// The two most recent origins and angles received, newest first, for interpolation.
    var latestOrigin = SIMD3<Float>.zero
    var previousOrigin = SIMD3<Float>.zero
    var latestAngles = SIMD3<Float>.zero
    var previousAngles = SIMD3<Float>.zero
    /// The server time of the message that last updated this entity.
    var messageTime: Double = 0
    /// Snap to the latest position at the next relink instead of interpolating.
    var forcesLink = false

    init(id: Int) {
        pose = EntityPose(id: id)
    }
}
