// SPDX-License-Identifier: GPL-2.0-or-later
// One frame of the 3D view follows id Software's WinQuake view.c (V_RenderView), r_main.c (R_RenderView_,
// R_SetupFrame, R_EdgeDrawing) and r_sky.c (R_InitSky, called as each map's textures load).
import QuakeAssets
import QuakeClient
import QuakeFoundation

extension SoftwareRenderer {
    /// Draws a frame: the 3D view, then the status bar, console and any centred text over it.
    ///
    /// ```swift
    /// renderer.render(frame)
    /// ```
    ///
    /// - Parameter frame: Everything the frame shows: the level, camera, entities, particles and HUD.
    public func render(_ frame: RenderFrame) {
        renderView(frame)
        drawOverlay(
            frame.hud, lineAdjust: projection.statusBarLineCount / framebuffer.overlayScale, viewRect: projection.rect)
    }

    /// Draws the 2D layer alone over black: the console and menus while no level is shown.
    ///
    /// ```swift
    /// renderer.renderScreen(hud)
    /// ```
    ///
    /// - Parameter hud: The 2D state to draw: console, menus and any other overlay.
    public func renderScreen(_ hud: HUDState) {
        framebuffer.overlayScale = resolvedHUDScale
        framebuffer.fill(x: 0, y: 0, width: framebuffer.width, height: framebuffer.height, color: 0)
        drawOverlay(hud, lineAdjust: 0, viewRect: nil)
    }

    /// Draws the 3D view only, reporting each stage to `stageObserver`.
    ///
    /// This is WinQuake's `V_RenderView` and `R_RenderView`. The world and brush entities are drawn through
    /// the edge scan, then alias models and sprites, the weapon and the particles, and the view is warped if
    /// the camera is underwater. The observer is called after the world, models, weapon, particles and
    /// screen stages with the framebuffer as it stands.
    ///
    /// ```swift
    /// renderer.renderView(frame)
    /// ```
    ///
    /// - Parameter frame: Everything the view shows: the level, camera, entities, particles and HUD time.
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

    /// Prepares the renderer for a new level: fresh per-map state, an empty surface cache, and the sky of its
    /// last sky texture.
    ///
    /// The scanner's pools and the brush-clipping pool are made afresh at the sizes of the level's profile
    /// (``ScanCapacity``), so a pool that grew for one level doesn't stay large for the next. Nothing happens
    /// when `level` is the level already prepared.
    ///
    /// - Parameter level: The level the frame shows.
    private func prepareLevel(_ level: ClientWorld) {
        guard world?.identity != level.identity else { return }
        let prepared = PreparedWorld(world: level)
        world = prepared
        capacity = ScanCapacity(level.profile)
        scan.resizePools(to: capacity)
        brushClip = BrushClipState(edgeCapacity: capacity.brushEdges)
        surfaceCache.removeAll()
        oldViewLeaf = nil
        staticPoses = []
        for brush in prepared.brushes {
            for texture in brush.tables.textures where texture.isSky { sky.load(texture) }
        }
    }

    /// Sets up the frame's count, view rectangle, camera axes, frustum and sky time.
    ///
    /// This is WinQuake's `R_SetupFrame`. It also makes the frame's entity list: the world as entity 0, then
    /// the visible entities up to ``ScanCapacity/visibleEntities``, which is 256 under the classic profile and
    /// no limit under the extended one. The count of pool refusals starts again from 0.
    ///
    /// - Parameter frame: The frame about to be drawn.
    private func setUpFrame(_ frame: RenderFrame) {
        frameCount += 1
        scan.poolRefusalCount = 0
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
