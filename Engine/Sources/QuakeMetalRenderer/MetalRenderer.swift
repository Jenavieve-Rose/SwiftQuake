// SPDX-License-Identifier: GPL-2.0-or-later
// The frame follows id Software's WinQuake view.c (V_RenderView), r_main.c (R_RenderView_, R_SetupFrame) and
// screen.c (SCR_UpdateScreen): the 3D view, then the 2D layer over it, then the palette to the screen.
import Metal
import QuakeAssets
import QuakeClient
import QuakeSoftwareRenderer

/// How many pixels the GPU draws the 3D view with.
///
/// The renderer draws the view into targets of this size and the present pass scales them to the image
/// rectangle. ``MetalRenderer/resolution`` holds the choice; changing it makes the renderer rebuild its
/// targets on the next frame.
///
/// ```swift
/// renderer.resolution = .lines(720)
/// ```
public enum RenderResolution: Sendable, Equatable, Hashable {
    /// The 2D layer's own pixels, scaled up when shown: 320 by 200 on a 4:3 screen, pixel for pixel what the
    /// software renderer draws.
    case classic

    /// One render pixel per device pixel of the image rectangle.
    case native

    /// This many rows, as wide as the image's shape asks, never more than native.
    ///
    /// The associated value is the number of rows. It is limited to the image rectangle's height, and to at
    /// least 1.
    case lines(Int)
}

/// How the Metal renderer fits the game to its window, and which HUD it draws.
///
/// ``MetalRenderer/display`` holds the options. The renderer reads them every frame, so a change shows on
/// the next one. The defaults give the retail look: a centred 4:3 picture with WinQuake's bar.
///
/// ```swift
/// var options = DisplayOptions()
/// options.fillsWindow = true
/// options.hudStyle = .modern
/// renderer.display = options
/// ```
public struct DisplayOptions: Sendable, Equatable {
    /// A Boolean value that indicates whether the picture fills the whole window instead of a centred 4:3
    /// area.
    ///
    /// The view widens to the window's shape (Hor+, vkQuake's `fov_adapt`) and the 2D layer keeps square
    /// pixels.
    public var fillsWindow = false

    /// Which HUD the 2D layer draws: WinQuake's bar, a translucent bar, or vkQuake's modern HUD.
    ///
    /// Anything but `.classic` lets the 3D view fill the screen behind the HUD.
    public var hudStyle = HUDStyle.classic

    /// How many window pixels each 2D pixel covers when filling the window; 0 picks the largest whole number
    /// that keeps at least 320 by 200 of 2D layer.
    public var hudScale = 0
    /// `scr_sbaralpha`: how opaque the translucent bar's backgrounds are.
    ///
    /// The value is limited to 0 through 1 when it is used.
    public var statusBarAlpha: Float = 0.75

    /// Creates options with the retail defaults.
    public init() {}
}

/// What ``MetalRenderer/render(_:to:)`` did with a frame.
///
/// ```swift
/// if try renderer.render(frame, to: target) == .skippedBusy { droppedFrames += 1 }
/// ```
public enum FrameOutcome: Sendable, Equatable {
    /// The frame was encoded and committed; it reaches the target when the GPU finishes it.
    case rendered

    /// Every frame slot was still in flight, so the frame was dropped rather than waited for.
    case skippedBusy

    /// The target had no drawable to give; the 3D view was drawn but not shown.
    case noDrawable
}

/// WinQuake's renderer on the GPU: draws the same `RenderFrame` the software renderer draws, in palette
/// indices, and shows it through the frame's palette.
///
/// Frames go to the GPU through the Metal 4 command API (`GPUCommands`). Up to `FrameSlots.count` frames are in
/// flight. The CPU never waits for the GPU in a normal frame: a frame that finds every slot busy is skipped.
/// Only the read-back helpers wait, and they say so.
///
/// Make one renderer for a game's assets and keep it. Each frame, give ``render(_:to:)`` the client's
/// `RenderFrame` and a ``PresentationTarget``; while no level is shown, ``renderScreen(_:palette:to:)`` draws
/// the console and menus alone. ``settings``, ``resolution`` and ``display`` change what is drawn.
/// ``keepsTargets`` and ``readTargets()`` are for tests and tools. All the GPU objects are made in
/// ``init(assets:device:)``; a level's buffers are made when a frame first shows it.
///
/// ```swift
/// let renderer = try MetalRenderer(assets: assets)
/// let outcome = try renderer.render(frame, to: target)
/// ```
@MainActor
public final class MetalRenderer {
    /// The GPU the renderer draws with.
    public let device: any MTLDevice

    /// The command queue, the frame slots and the completion bookkeeping every frame goes through.
    let commands: GPUCommands

    /// The software renderer's settings that the Metal renderer follows too, such as the view size and
    /// the crosshair.
    public var settings = RendererSettings()

    /// How many pixels the 3D view is drawn with.
    public var resolution = RenderResolution.classic

    /// How the game fits the window, and which HUD is drawn.
    public var display = DisplayOptions()

    /// A Boolean value that indicates whether each frame's targets are kept so that `readTargets` can copy
    /// them.
    ///
    /// Tests and tools set it, at a cost in GPU time.
    public var keepsTargets = false

    /// Every render and compute pipeline state and depth state, made once when the renderer is.
    let pipelines: RenderPipelines

    /// The upload arenas, one for each frame in flight, that each frame's per-frame data is copied into.
    let arenas: [UploadArena]

    /// The colormap, the ripple tables and the upload arenas: resident for the renderer's whole life.
    let residency: ResidencyGroup
    /// Bindings for the vertex and fragment stages.
    ///
    /// Metal 4 snapshots a table at each draw, so one table per stage serves every pass.
    let vertexArguments: any MTL4ArgumentTable

    /// The fragment stage's argument table: twelve buffers and two textures, rebound for each draw.
    let fragmentArguments: any MTL4ArgumentTable

    /// The 64 light levels of 256 colours each, as WinQuake's `host_colormap` has them.
    let colormap: any MTLBuffer

    /// The table the world shader uses to ripple water, slime, lava and teleporter faces.
    let surfaceRipple: any MTLBuffer

    /// The table the compose pass uses to warp the screen under water.
    let screenRipple: any MTLBuffer

    /// The software overlay that draws the 2D layer: the HUD, console, menus and notifications.
    var overlay: ScreenOverlay

    /// The render targets for the current render size, or `nil` before the first frame.
    var targets: SceneTargets?

    /// The level being drawn; a new level replaces it and the old one's buffers go when its frames complete.
    private(set) var level: LevelResources?
    /// The 2D layer's size this frame: 320 by 200 unless the window is filled.
    public private(set) var canvas = ScreenGeometry.classic
    /// The view rectangle of the last frame, in 2D layer pixels.
    public private(set) var viewRect = PixelRect(x: 0, y: 0, width: 0, height: 0)

    /// Creates a renderer for a game's assets.
    ///
    /// Everything that doesn't change from frame to frame is made here: the command queue, every pipeline,
    /// the upload arenas, the colormap and ripple tables, the argument tables and the 2D layer's pictures.
    ///
    /// ```swift
    /// let renderer = try MetalRenderer(assets: assets)
    /// ```
    ///
    /// - Parameters:
    ///   - assets: The game's data, which supplies the colormap and the 2D layer's pictures.
    ///   - device: The GPU to use, or `nil` for the system's default.
    /// - Throws: ``MetalRendererError/unavailable(_:)`` when there is no GPU or something can't be made.
    public init(assets: GameAssets, device: (any MTLDevice)? = nil) throws(MetalRendererError) {
        guard let device = device ?? MTLCreateSystemDefaultDevice() else { throw .unavailable("a GPU") }
        self.device = device
        commands = try GPUCommands(device: device)
        pipelines = try RenderPipelines(device: device)
        residency = try ResidencyGroup(device: device, label: "Renderer")
        var arenas: [UploadArena] = []
        for _ in 0..<FrameSlots.count { arenas.append(try UploadArena(device: device, residency: residency)) }
        self.arenas = arenas
        colormap = try device.makeSharedBuffer(assets.colormap.table, label: "Colormap")
        let tables = TurbulenceTables()
        surfaceRipple = try device.makeSharedBuffer(tables.surface, label: "Surface ripple")
        screenRipple = try device.makeSharedBuffer(
            tables.screen.map { Int32(truncatingIfNeeded: $0) }, label: "Screen ripple")
        residency.add([colormap, surfaceRipple, screenRipple])
        vertexArguments = try device.makeArgumentTable(buffers: 2, textures: 0, label: "Vertex arguments")
        fragmentArguments = try device.makeArgumentTable(buffers: 12, textures: 2, label: "Fragment arguments")
        do {
            overlay = ScreenOverlay(pictures: try PictureLibrary(assets: assets))
        } catch {
            throw .unavailable("the 2D layer's pictures: \(error)")
        }
    }

    /// Bytes the current level holds on the GPU.
    public var levelByteCount: Int { level?.byteCount ?? 0 }

    /// The Metal 4 queue every frame is committed to.
    public var queue: any MTL4CommandQueue { commands.queue }

    /// Frames the GPU has not finished yet.
    public var framesInFlight: Int { slots.inFlightCount }

    /// The frame slots, which say how many frames are in flight.
    var slots: FrameSlots { commands.slots }

    /// Draws `frame` and shows it on `target`.
    ///
    /// The frame is encoded into one command buffer and committed without waiting. If every frame slot is
    /// still in flight, nothing is drawn and the result says so. The command buffer is committed even if
    /// encoding throws, so the slot always comes back.
    ///
    /// ```swift
    /// let outcome = try renderer.render(frame, to: target)
    /// ```
    ///
    /// - Parameters:
    ///   - frame: What the client wants drawn: the world, entities, camera, HUD and palette.
    ///   - target: Where to show the frame.
    /// - Returns: Whether the frame was drawn, skipped or had nowhere to go.
    /// - Throws: ``MetalRendererError/unavailable(_:)`` when a resource can't be made, or when the frame's
    ///   data doesn't fit the upload arena.
    @discardableResult
    public func render(_ frame: RenderFrame, to target: any PresentationTarget) throws(MetalRendererError)
        -> FrameOutcome
    {
        guard let frameCommands = try commands.beginFrame(label: "Frame \(frame.number)") else { return .skippedBusy }
        defer { commit(frameCommands, to: target) }
        return try encode(frame, slot: frameCommands.slot, target: target, commandBuffer: frameCommands.buffer)
    }

    /// Commits a frame with everything it reads resident and alive, presenting the target's drawable if it
    /// gave one.
    ///
    /// This runs even when encoding failed, so the slot always comes back.
    ///
    /// - Parameters:
    ///   - frame: The frame's command buffer and slot.
    ///   - target: The presentation target, which supplies the drawable and its residency set.
    func commit(_ frame: FrameCommands, to target: any PresentationTarget) {
        var sets = [residency.prepared, target.residencySet]
        var holding: [AnyObject] = []
        if let targets {
            sets.append(targets.residency.prepared)
            holding += targets.resources
        }
        if let level {
            sets.append(level.residency.prepared)
            holding.append(level)
        }
        commands.commit(frame, residency: sets, holding: holding, drawable: target.takeDrawable())
    }

    /// Draws the 2D layer alone over black, at this renderer's canvas.
    ///
    /// This is the console and menus while no level is shown. It follows the same slot, arena and present
    /// steps as ``render(_:to:)``, without a 3D view.
    ///
    /// ```swift
    /// try renderer.renderScreen(hud, palette: assets.palette, to: target)
    /// ```
    ///
    /// - Parameters:
    ///   - hud: The HUD state to draw: console, menu, notifications.
    ///   - palette: The 256 colours as red, green and blue bytes.
    ///   - target: Where to show the screen.
    /// - Returns: Whether the screen was drawn, skipped or had nowhere to go.
    /// - Throws: ``MetalRendererError/unavailable(_:)`` when a resource can't be made, or when the data
    ///   doesn't fit the upload arena.
    @discardableResult
    public func renderScreen(_ hud: HUDState, palette: [UInt8], to target: any PresentationTarget)
        throws(MetalRendererError) -> FrameOutcome
    {
        guard let frameCommands = try commands.beginFrame(label: "Screen") else { return .skippedBusy }
        defer { commit(frameCommands, to: target) }
        let commandBuffer = frameCommands.buffer
        let arena = arenas[frameCommands.slot]
        arena.reset()
        let layout = target.layout
        try prepareTargets(for: layout)
        guard let targets else { throw .unavailable("render targets") }
        // Black first, then the layer: every pixel is drawn, so the scene texture is never read.
        var layer = drawLayer(hud, lines: 0, viewRect: nil)
        for index in layer.indices where layer[index] >= 256 { layer[index] = 0 }
        let scale = SIMD2(Float(targets.width) / Float(canvas.width), Float(targets.height) / Float(canvas.height))
        let screen = ScreenLayer(
            overlayOffset: try arena.append(layer),
            uniformsOffset: try arena.append(
                ScreenUniforms(viewRect: .zero, renderSize: canvasSize(scale: scale), warp: .zero)))
        if keepsTargets { encodeCompose(screen, targets: targets, arena: arena, commandBuffer: commandBuffer) }
        return try encodePresent(
            screen, palette: palette, layout: layout, arena: arena, targets: targets, target: target,
            commandBuffer: commandBuffer)
    }

    /// Encodes a whole frame: the 3D scene, the 2D layer and the palette pass.
    ///
    /// - Parameters:
    ///   - frame: What to draw.
    ///   - slot: The frame slot, which picks the upload arena.
    ///   - target: Where the frame is shown.
    ///   - commandBuffer: The command buffer to encode into.
    /// - Returns: The outcome of the present pass.
    /// - Throws: ``MetalRendererError/unavailable(_:)`` when a resource can't be made or the arena is full.
    private func encode(
        _ frame: RenderFrame, slot: Int, target: any PresentationTarget, commandBuffer: any MTL4CommandBuffer
    ) throws(MetalRendererError) -> FrameOutcome {
        let arena = arenas[slot]
        arena.reset()
        let layout = target.layout
        try prepareTargets(for: layout)
        try prepareLevel(frame.world)
        guard let targets, let level else { throw .unavailable("render targets") }
        let view = frameView(camera: frame.camera, intermission: frame.hud.intermission != nil, targets: targets)
        viewRect = view.projection.rect
        let plan = try FramePlan.build(frame, view: view, level: level, renderer: self, arena: arena)
        let screen = try composeLayer(frame, view: view, arena: arena)
        encodeScene(plan, view: view, level: level, arena: arena, targets: targets, commandBuffer: commandBuffer)
        if keepsTargets { encodeCompose(screen, targets: targets, arena: arena, commandBuffer: commandBuffer) }
        return try encodePresent(
            screen, palette: frame.palette, layout: layout, arena: arena, targets: targets, target: target,
            commandBuffer: commandBuffer)
    }

    /// Returns the camera, projection and render scale of a frame.
    ///
    /// - Parameters:
    ///   - camera: The frame's camera.
    ///   - intermission: Whether the intermission screen is showing, which uses the whole view.
    ///   - targets: The render targets, whose size and the canvas give the render scale.
    /// - Returns: The view.
    func frameView(camera: Camera, intermission: Bool, targets: SceneTargets) -> FrameView {
        let projection = ViewProjection(
            viewSize: settings.viewSize, fieldOfView: canvas.adaptedFieldOfView(camera.fieldOfView.x),
            intermission: intermission, screen: canvas,
            statusBarLines: display.hudStyle.viewFillsScreen ? 0 : nil)
        let orientation = ViewOrientation(camera: camera, screenEdges: projection.screenEdges)
        let scale = SIMD2(Float(targets.width) / Float(canvas.width), Float(targets.height) / Float(canvas.height))
        return FrameView(camera: camera, orientation: orientation, projection: projection, renderScale: scale)
    }

    /// Returns the 2D layer's geometry for a layout.
    ///
    /// The geometry is WinQuake's 320 by 200 in a 4:3 picture, or, filling the window, square pixels at a
    /// whole-number scale, no larger than the software tables allow.
    ///
    /// ```swift
    /// renderer.display.fillsWindow = true
    /// let canvas = renderer.canvasGeometry(for: target.layout)
    /// ```
    ///
    /// - Parameter layout: The target's size and where the image sits in it.
    /// - Returns: The canvas's size in 2D pixels and the display aspect it is drawn at.
    public func canvasGeometry(for layout: PresentationLayout) -> ScreenGeometry {
        guard display.fillsWindow else { return .classic }
        let width = max(layout.imageRect.width, 1)
        let height = max(layout.imageRect.height, 1)
        // Auto follows vkQuake's default scr_relativescale 2: 0.0026 of the height, rounded to a whole pixel,
        // and never so large that 320 by 200 no longer fits.
        let relative = Int((Double(height) * 0.0026).rounded())
        var scale = display.hudScale > 0 ? display.hudScale : max(1, min(relative, height / 200, width / 320))
        // The canvas keeps to WinQuake's own MAXWIDTH and MAXHEIGHT.
        let (largestWidth, largestHeight) = (1280, 1024)
        scale = max(
            scale, (width + largestWidth - 1) / largestWidth, (height + largestHeight - 1) / largestHeight)
        return ScreenGeometry(
            width: width / scale, height: height / scale, displayAspect: Double(width) / Double(height))
    }

    /// Returns the render size the resolution setting asks for on this layout.
    ///
    /// - Parameter layout: The target's size and where the image sits in it.
    /// - Returns: The width and height of the render targets, in pixels, each at least 1.
    func renderSize(for layout: PresentationLayout) -> (width: Int, height: Int) {
        let image = layout.imageRect
        switch resolution {
        case .classic: return (canvas.width, canvas.height)
        case .native: return (max(image.width, 1), max(image.height, 1))
        case .lines(let lines):
            let height = max(min(lines, image.height), 1)
            let width = Int((Double(height) * Double(image.width) / Double(max(image.height, 1))).rounded())
            return (max(width, 1), height)
        }
    }

    /// Rebuilds the scene targets when the render size changes (a resize or a resolution switch).
    ///
    /// This also updates ``canvas`` for the layout. Targets that already have the right size, and are
    /// readable if ``keepsTargets`` asks for it, are kept.
    ///
    /// - Parameter layout: The target's size and where the image sits in it.
    /// - Throws: ``MetalRendererError/unavailable(_:)`` when the targets can't be made.
    func prepareTargets(for layout: PresentationLayout) throws(MetalRendererError) {
        canvas = canvasGeometry(for: layout)
        let size = renderSize(for: layout)
        if let targets, targets.matches(width: size.width, height: size.height, isReadable: keepsTargets) { return }
        targets = try SceneTargets(
            device: device, width: size.width, height: size.height, isReadable: keepsTargets)
    }

    /// Uploads a new level's brush models, releasing the previous level's.
    ///
    /// Nothing happens when `world` is the level already loaded.
    ///
    /// - Parameter world: The client's world for the frame.
    /// - Throws: ``MetalRendererError/unavailable(_:)`` when a buffer or texture can't be made.
    private func prepareLevel(_ world: ClientWorld) throws(MetalRendererError) {
        guard level?.identity != world.identity else { return }
        level = nil
        level = try LevelResources(world: world, device: device)
    }

    /// Drops the current level, as a disconnect does.
    public func releaseLevel() {
        level = nil
    }
}
