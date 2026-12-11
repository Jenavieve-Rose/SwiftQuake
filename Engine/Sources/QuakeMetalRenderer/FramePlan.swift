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
struct BrushDraw {
    let brush: GPUBrush
    let indexOffset: Int
    let indexCount: Int
    let frameOffset: Int
    let drawOffset: Int
}

/// One alias model, view weapon or sprite draw.
struct ModelDraw {
    enum Kind { case alias, weapon, sprite }
    let kind: Kind
    let texels: any MTLBuffer
    let vertexOffset: Int
    let vertexCount: Int
    let uniformOffset: Int
}

/// Everything one frame of the 3D view draws, uploaded into its slot's arena and ready to encode.
struct FramePlan {
    var sceneOffset = 0
    var stylesOffset = 0
    var lightsOffset = 0
    var skyOffset = 0
    var brushDraws: [BrushDraw] = []
    var modelDraws: [ModelDraw] = []
    var particleOffset = 0
    var particleCount = 0

    /// R_RenderView_'s order: world, brush entities, models and sprites, the weapon, then particles.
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

/// Builds a `FramePlan`, appending every record the frame's draws read to the arena.
struct FrameBuilder {
    let frame: RenderFrame
    let view: FrameView
    let level: LevelResources
    let settings: RendererSettings
    let arena: UploadArena
    let worldToClip: simd_float4x4
    /// `drawList`, worked out once per frame.
    var entityList: [EntityPose] = []
    var plan = FramePlan()

    init(frame: RenderFrame, view: FrameView, level: LevelResources, settings: RendererSettings, arena: UploadArena) {
        self.frame = frame
        self.view = view
        self.level = level
        self.settings = settings
        self.arena = arena
        worldToClip = ClipSpace.worldToClip(camera: frame.camera, projection: view.projection)
        entityList = drawList
    }

    /// `MAX_VISEDICTS` under the classic profile; the extended profile draws every entity in view.
    var drawListCapacity: Int {
        let limit = frame.world.profile.limits.visibleEntities
        return limit.overflow == .grows ? .max : limit.capacity
    }

    /// The entities R_DrawBEntitiesOnList and R_DrawEntitiesOnList walk (`cl_visedicts`): the moving ones,
    /// then the static ones R_StoreEfrags files from leaves in the PVS that the frustum touches.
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

    /// The scene uniforms, light styles, dynamic lights and sky tile every world draw shares.
    mutating func addSharedState() throws(MetalRendererError) {
        let rect = view.projection.rect
        let scale = view.renderScale
        var sky = level.sky
        sky.setFrame(clientTime: frame.hud.time)
        sky.make()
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
        plan.skyOffset = try arena.append(Self.compactTile(sky))
    }

    // The composed tile is 128 rows of 256 bytes with the sky in the first 128 of each; the shader reads 128.
    private static func compactTile(_ sky: SkyLayer) -> [UInt8] {
        var tile = [UInt8](repeating: 0, count: SkyLayer.size * SkyLayer.size)
        for row in 0..<SkyLayer.size {
            for column in 0..<SkyLayer.size {
                tile[row * SkyLayer.size + column] = sky.tile[row * SkyLayer.size * 2 + column]
            }
        }
        return tile
    }
}
