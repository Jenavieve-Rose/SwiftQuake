// SPDX-License-Identifier: GPL-2.0-or-later
// One frame of the 3D view follows id Software's WinQuake view.c (V_RenderView), r_main.c (R_RenderView_,
// R_SetupFrame, R_EdgeDrawing) and r_sky.c (R_InitSky, called as each map's textures load).
import QuakeAssets
import QuakeClient
import QuakeFoundation

extension SoftwareRenderer {
    /// Draws a frame: the 3D view, then the status bar, console and any centred text over it.
    public func render(_ frame: RenderFrame) {
        renderView(frame)
        drawOverlay(
            frame.hud, lineAdjust: projection.statusBarLineCount / framebuffer.overlayScale, viewRect: projection.rect)
    }

    /// The 2D layer alone over black: the console and menus while no level is shown.
    public func renderScreen(_ hud: HUDState) {
        framebuffer.overlayScale = resolvedHUDScale
        framebuffer.fill(x: 0, y: 0, width: framebuffer.width, height: framebuffer.height, color: 0)
        drawOverlay(hud, lineAdjust: 0, viewRect: nil)
    }

    /// V_RenderView and R_RenderView: the 3D view only, reporting each stage to `stageObserver`.
    public func renderView(_ frame: RenderFrame) {
        prepareLevel(frame.world)
        world?.fileStaticEntities(frame.staticEntities)
        if staticPoses.count != frame.staticEntities.count { staticPoses = frame.staticEntities.map(\.pose) }
        time = frame.hud.time
        lightStyleValues = frame.lightStyleValues
        lights = frame.lights
        scores = frame.hud.scores
        models = frame.world.models
        setUpFrame(frame)
        pushDynamicLights()
        markLeaves(viewLeaf: frame.viewLeaf, visible: frame.potentiallyVisibleSet)
        beginEdgeFrame()
        renderWorld()
        drawBrushEntities()
        scanEdges()
        stageObserver?(.world, framebuffer)
        drawEntities()
        stageObserver?(.models, framebuffer)
        if frame.drawsViewWeapon, let weapon = frame.viewWeapon {
            drawViewModel(weapon, fieldOfView: frame.camera.fieldOfView.x)
        }
        stageObserver?(.weapon, framebuffer)
        drawParticles(frame.particles)
        stageObserver?(.particles, framebuffer)
        if warpsView { warpScreen() }
        stageObserver?(.screen, framebuffer)
    }

    /// `settings.hudScale` for this screen: 0 is the largest scale that keeps 320 by 200 of 2D layer.
    var resolvedHUDScale: Int {
        let largest = max(1, min(framebuffer.width / 320, framebuffer.height / 200))
        return settings.hudScale <= 0 ? largest : min(settings.hudScale, largest)
    }

    /// A new level: fresh per-map state, an empty surface cache, and the sky of its last sky texture.
    private func prepareLevel(_ level: ClientWorld) {
        guard world?.identity != level.identity else { return }
        let prepared = PreparedWorld(world: level)
        world = prepared
        capacity = ScanCapacity(level.profile)
        edges = Array(repeating: ScanEdge(), count: capacity.edges + EdgeNode.firstEmitted)
        surfaces = Array(repeating: ScanSurface(), count: capacity.surfaces + SurfaceSlot.firstFace)
        brushClip = BrushClipState(edgeCapacity: capacity.brushEdges)
        surfaceCache.removeAll()
        oldViewLeaf = nil
        staticPoses = []
        for brush in prepared.brushes {
            for texture in brush.tables.textures where texture.isSky { sky.load(texture) }
        }
    }

    /// R_SetupFrame: the frame count, view rectangle, camera axes, frustum and sky time.
    private func setUpFrame(_ frame: RenderFrame) {
        frameCount += 1
        poolRefusalCount = 0
        // A scaled status bar takes as many more rows of the screen (`sb_lines` times the scale).
        framebuffer.overlayScale = resolvedHUDScale
        let intermission = frame.hud.intermission != nil
        let barLines = ViewProjection.statusBarLines(viewSize: settings.viewSize, intermission: intermission)
        projection = ViewProjection(
            viewSize: settings.viewSize, fieldOfView: frame.camera.fieldOfView.x, intermission: intermission,
            screen: screen, statusBarLines: barLines * framebuffer.overlayScale)
        view = ViewOrientation(camera: frame.camera, screenEdges: projection.screenEdges)
        let contents = world?.map.leaves[frame.viewLeaf].contents.rawValue ?? BSPContents.empty.rawValue
        warpsView = settings.warpsUnderwater && contents <= BSPContents.water.rawValue
        sky.setFrame(clientTime: time)
        entities.removeAll(keepingCapacity: true)
        entities.append(EntityPose(id: 0))
        entities.append(contentsOf: frame.visibleEntities.prefix(capacity.visibleEntities))
    }
}
