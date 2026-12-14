// SPDX-License-Identifier: GPL-2.0-or-later
// The draw list follows id Software's WinQuake r_main.c (R_RenderView_: world, brush entities, alias models
// and sprites, view model, particles) and r_bsp.c (R_DrawBEntitiesOnList's culling and R_RotateBmodel).
import Metal
import QuakeAssets
import QuakeClient
import QuakeFoundation
import QuakeSoftwareRenderer
import simd

/// One brush model draw: the visible faces' triangles and their per-frame states in the upload arena.
///
/// ``FrameBuilder/addBrushes()`` makes one for the world and one for each brush entity that survives
/// culling. The offsets are byte offsets into the frame's ``UploadArena`` buffer, where the draw's index
/// list, ``FaceFrame`` records and ``DrawUniforms`` were written; the vertices, face records and textures
/// are in the model's ``GPUBrush``, which is made once per level.
///
/// ```swift
/// let draw = BrushDraw(
///     brush: brush, indexOffset: try arena.append(indices), indexCount: indices.count,
///     frameOffset: try arena.append(states), drawOffset: try arena.append(draw))
/// ```
struct BrushDraw {
    /// The brush model's vertices, face records, textures and lightmaps on the GPU.
    let brush: GPUBrush

    /// The byte offset in the arena of the draw's list of `UInt32` vertex indices.
    let indexOffset: Int

    /// The number of indices to draw, three for each triangle.
    let indexCount: Int

    /// The byte offset in the arena of the draw's ``FaceFrame`` records, one for each face of the model.
    let frameOffset: Int

    /// The byte offset in the arena of the draw's ``DrawUniforms``.
    let drawOffset: Int
}

/// One alias model, view weapon or sprite draw.
///
/// ``FrameBuilder/addEntities()`` and ``FrameBuilder/addViewWeapon()`` make one for each model or sprite
/// they draw. The vertices and uniforms were written into the frame's ``UploadArena``; the offsets say
/// where.
///
/// ```swift
/// let draw = ModelDraw(
///     kind: .sprite, texels: texels, vertexOffset: try arena.append(vertices), vertexCount: vertices.count,
///     uniformOffset: try arena.append(uniforms))
/// ```
struct ModelDraw {
    /// The kinds of thing a ``ModelDraw`` can draw.
    ///
    /// The encoder chooses the pipeline, the culling and the depth range from the kind: sprites use their
    /// own pipeline and aren't culled, and the weapon is drawn in a reduced depth range so that it stays in
    /// front of the world. The vertices and uniforms have the same layout for all three.
    enum Kind {
        /// An alias model that is an entity in the world.
        case alias

        /// The alias model the player holds, drawn after the world and entities.
        case weapon

        /// A sprite, drawn as a flat rectangle.
        case sprite
    }

    /// What the draw is, which decides how it is drawn.
    let kind: Kind

    /// The buffer of palette indices for the skin or sprite frame, one byte for each texel.
    let texels: any MTLBuffer

    /// The byte offset in the arena of the draw's ``ModelVertex`` records.
    let vertexOffset: Int

    /// The number of vertices to draw, three for each triangle.
    let vertexCount: Int

    /// The byte offset in the arena of the draw's ``ModelUniforms``.
    let uniformOffset: Int
}

/// Everything one frame of the 3D view draws, uploaded into its slot's arena and ready to encode.
///
/// ``build(_:view:level:renderer:arena:)`` makes one plan for each frame, in the order of WinQuake's
/// `R_RenderView_` (`r_main.c`): the world, brush entities, alias models and sprites, the view weapon,
/// then particles. The plan holds no vertex data of its own. Its offsets are byte offsets into the
/// slot's ``UploadArena``, and the encoder binds the arena's buffer at those offsets. The scene,
/// styles, lights and sky offsets are always valid; the particle offset is valid only when
/// ``particleCount`` isn't 0.
///
/// ```swift
/// let plan = try FramePlan.build(frame, view: view, level: level, renderer: self, arena: arena)
/// for draw in plan.brushDraws { /* bind draw.brush, then the arena at draw.indexOffset */ }
/// ```
struct FramePlan {
    /// The byte offset in the arena of the frame's ``SceneUniforms``.
    var sceneOffset = 0

    /// The byte offset in the arena of the 64 light style values, each an `Int32`.
    var stylesOffset = 0

    /// The byte offset in the arena of the frame's ``LightRecord`` values.
    ///
    /// When the frame has no dynamic lights this holds one record of zeros, so that the shader always has
    /// something to bind.
    var lightsOffset = 0

    /// The byte offset in the arena of the composed sky tile.
    var skyOffset = 0

    /// The brush draws: the world first, then each brush entity.
    var brushDraws: [BrushDraw] = []

    /// The alias model, sprite and view weapon draws, in the order they are drawn.
    var modelDraws: [ModelDraw] = []

    /// The byte offset in the arena of the frame's ``ScreenPoint`` records.
    ///
    /// The offset means something only when ``particleCount`` isn't 0.
    var particleOffset = 0

    /// The number of particles to draw.
    var particleCount = 0

    /// Returns the plan for one frame, with everything its draws read already uploaded to `arena`.
    ///
    /// The draws are added in WinQuake's `R_RenderView_` order: shared state, the world and brush
    /// entities, then alias models and sprites if ``RendererSettings`` allows entities, the view weapon if
    /// it allows the view model, and last the particles.
    ///
    /// - Parameters:
    ///   - frame: The client's state for the frame: camera, entities, lights, particles and HUD.
    ///   - view: The frame's camera as the CPU side of the renderer uses it.
    ///   - level: The GPU resources of the loaded level.
    ///   - renderer: The renderer, for its settings.
    ///   - arena: The slot's upload arena, reset for this frame; the plan's offsets point into it.
    /// - Returns: The plan, ready to encode.
    /// - Throws: ``MetalRendererError`` when a buffer can't be made, whether for the arena to grow or for a texture.
    @MainActor
    static func build(
        _ frame: RenderFrame, view: FrameView, level: LevelResources, renderer: MetalRenderer, arena: UploadArena
    ) throws(MetalRendererError) -> FramePlan {
        var builder = FrameBuilder(
            frame: frame, view: view, level: level, settings: renderer.settings, arena: arena)
        try builder.addSharedState()
        try builder.addBrushes()
        if renderer.settings.drawsEntities { try builder.addEntities() }
        if renderer.settings.drawsViewModel { try builder.addViewWeapon() }
        try builder.addParticles()
        return builder.plan
    }
}

/// Builds a ``FramePlan``, appending every record the frame's draws read to the arena.
///
/// ``FramePlan/build(_:view:level:renderer:arena:)`` makes one for each frame and calls its `add…` methods
/// in turn. Those methods live in extensions in `FramePlan+Brushes.swift`, `FramePlan+Models.swift` and
/// `FramePlan+Effects.swift`; each appends records to ``arena`` and records their offsets in ``plan``.
///
/// ```swift
/// var builder = FrameBuilder(frame: frame, view: view, level: level, settings: settings, arena: arena)
/// try builder.addSharedState()
/// try builder.addBrushes()
/// let plan = builder.plan
/// ```
struct FrameBuilder {
    /// The client's state for the frame.
    let frame: RenderFrame

    /// The frame's camera as the CPU side of the renderer uses it.
    let view: FrameView

    /// The GPU resources of the loaded level.
    let level: LevelResources

    /// The renderer's settings, which decide what is drawn and how bright the ambient light is.
    let settings: RendererSettings

    /// The arena every record is appended to.
    let arena: UploadArena

    /// The matrix that takes a world position to clip space, worked out once for the frame.
    let worldToClip: simd_float4x4

    /// The entities to draw, worked out once per frame from ``drawList``.
    var entityList: [EntityPose] = []

    /// The plan being built.
    var plan = FramePlan()

    /// Creates a builder for one frame.
    ///
    /// - Parameters:
    ///   - frame: The client's state for the frame.
    ///   - view: The frame's camera.
    ///   - level: The GPU resources of the loaded level.
    ///   - settings: The renderer's settings.
    ///   - arena: The arena to append records to.
    init(frame: RenderFrame, view: FrameView, level: LevelResources, settings: RendererSettings, arena: UploadArena) {
        self.frame = frame
        self.view = view
        self.level = level
        self.settings = settings
        self.arena = arena
        worldToClip = ClipSpace.worldToClip(camera: frame.camera, projection: view.projection)
        entityList = drawList
    }

    /// The most entities the draw list holds under the level's profile.
    ///
    /// The classic profile stops at WinQuake's `MAX_VISEDICTS` (`client.h`), 256. The extended profile has no
    /// limit, because vkQuake's list grows as it fills, so the value is `Int.max` and every entity in view is
    /// drawn.
    var drawListCapacity: Int {
        let limit = frame.world.profile.limits.visibleEntities
        return limit.overflow == .grows ? .max : limit.capacity
    }

    /// The entities WinQuake's `R_DrawBEntitiesOnList` and `R_DrawEntitiesOnList` walk (`cl_visedicts`).
    ///
    /// The list holds the moving entities first, then the static ones that `R_StoreEfrags` files from
    /// leaves in the PVS that the frustum touches. It stops at ``drawListCapacity``, which only the classic
    /// profile can reach.
    ///
    /// - Complexity: O(*n* + *m* × *k*), where *n* is the number of moving entities, *m* the number of
    ///   static entities and *k* the number of leaves each one touches.
    var drawList: [EntityPose] {
        var list = Array(frame.visibleEntities.prefix(drawListCapacity))
        let map = frame.world.map
        for entity in frame.staticEntities where list.count < drawListCapacity {
            let isSeen = entity.leaves.contains { leaf in
                map.leaves.indices.contains(leaf) && frame.potentiallyVisibleSet.contains(leaf: leaf)
                    && view.mayShow(map.leaves[leaf].bounds)
            }
            if isSeen { list.append(entity.pose) }
        }
        return list
    }

    /// Appends the scene uniforms, light styles, dynamic lights and sky tile that every world draw shares.
    ///
    /// Only the first ``DynamicLightMarks/capacity`` lights are used, which is as many as the extended
    /// profile has. 64 light styles are written. The offsets of the four records are stored in ``plan``.
    ///
    /// - Throws: ``MetalRendererError`` when the arena can't grow to hold the records.
    mutating func addSharedState() throws(MetalRendererError) {
        let rect = view.projection.rect
        let scale = view.renderScale
        var sky = level.sky
        sky.setFrame(clientTime: frame.hud.time)
        let lights = frame.lights.prefix(DynamicLightMarks.capacity)
        let scene = SceneUniforms(
            worldToClip: worldToClip, eye: SIMD4(frame.camera.origin, 1), forward: SIMD4(view.orientation.forward, 0),
            right: SIMD4(view.orientation.right, 0), up: SIMD4(view.orientation.up, 0),
            sky: SIMD4(
                sky.time * SkyLayer.speed, Float(max(rect.width, rect.height)), 1 / scale.x, 1 / scale.y),
            viewRect: SIMD4(
                Float(rect.x) * scale.x, Float(rect.y) * scale.y, Float(rect.width) * scale.x,
                Float(rect.height) * scale.y),
            settings: SIMD4(
                Int32(lights.count), Int32(TurbulenceTables.phase(time: frame.hud.time)),
                Int32(truncatingIfNeeded: settings.ambientLight), level.world.map.lighting.isEmpty ? 0 : 1))
        plan.sceneOffset = try arena.append(scene)
        var styles = [Int32](repeating: 0, count: 64)
        for (index, value) in frame.lightStyleValues.prefix(64).enumerated() {
            styles[index] = Int32(truncatingIfNeeded: value)
        }
        plan.stylesOffset = try arena.append(styles)
        let records = lights.map { light in
            LightRecord(
                originRadius: SIMD4(light.origin, light.radius), minimumLight: SIMD4(light.minimumLight, 0, 0, 0))
        }
        plan.lightsOffset = try arena.append(
            records.isEmpty ? [LightRecord(originRadius: .zero, minimumLight: .zero)] : records)
        plan.skyOffset = try arena.append(sky.composedTile())
    }
}
