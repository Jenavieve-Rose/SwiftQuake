// SPDX-License-Identifier: GPL-2.0-or-later
// The frame follows id Software's WinQuake view.c (V_RenderView), r_main.c (R_RenderView_, R_SetupFrame) and
// screen.c (SCR_UpdateScreen): the 3D view, then the 2D layer over it, then the palette to the screen.
import Metal
import QuakeAssets
import QuakeClient
import QuakeSoftwareRenderer

/// How many pixels the GPU draws the 3D view with.
public enum RenderResolution: Sendable, Equatable, Hashable {
    /// The 2D layer's own pixels, scaled up when shown: 320 by 200 on a 4:3 screen, pixel for pixel what the
    /// software renderer draws.
    case classic
    /// One render pixel per device pixel of the image rectangle.
    case native
    /// This many rows, as wide as the image's shape asks, never more than native.
    case lines(Int)
}

/// How the Metal renderer fits the game to its window, and which HUD it draws.
public struct DisplayOptions: Sendable, Equatable {
    /// Fill the whole window instead of a centred 4:3 picture. The view widens to the window's shape (Hor+,
    /// vkQuake's `fov_adapt`) and the 2D layer keeps square pixels.
    public var fillsWindow = false
    public var hudStyle = HUDStyle.classic
    /// How many window pixels each 2D pixel covers when filling the window; 0 picks the largest whole number
    /// that keeps at least 320 by 200 of 2D layer.
    public var hudScale = 0
    /// `scr_sbaralpha`: how opaque the translucent bar's backgrounds are.
    public var statusBarAlpha: Float = 0.75

    public init() {}
}

/// What `render` did with a frame.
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
@MainActor
public final class MetalRenderer {
    public let device: any MTLDevice
    let commands: GPUCommands
    public var settings = RendererSettings()
    public var resolution = RenderResolution.classic
    public var display = DisplayOptions()
    /// Keep each frame's targets so `readTargets` can copy them: for tests and tools, at a cost in GPU time.
    public var keepsTargets = false

    let pipelines: RenderPipelines
    let arenas: [UploadArena]
    /// The colormap, the ripple tables and the upload arenas: resident for the renderer's whole life.
    let residency: ResidencyGroup
    /// Bindings for the vertex and fragment stages. Metal 4 snapshots a table at each draw, so one table per
    /// stage serves every pass.
    let vertexArguments: any MTL4ArgumentTable
    let fragmentArguments: any MTL4ArgumentTable
    let colormap: any MTLBuffer
    let surfaceRipple: any MTLBuffer
    let screenRipple: any MTLBuffer
    var overlay: ScreenOverlay
    var targets: SceneTargets?
    /// The level being drawn; a new level replaces it and the old one's buffers go when its frames complete.
    private(set) var level: LevelResources?
    /// The 2D layer's size this frame: 320 by 200 unless the window is filled.
    public private(set) var canvas = ScreenGeometry.classic
    /// The view rectangle of the last frame, in 2D layer pixels.
    public private(set) var viewRect = PixelRect(x: 0, y: 0, width: 0, height: 0)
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

    var slots: FrameSlots { commands.slots }

    /// Draws `frame` and shows it on `target`.
    @discardableResult
    public func render(_ frame: RenderFrame, to target: any PresentationTarget) throws(MetalRendererError)
        -> FrameOutcome
    {
        guard let frameCommands = try commands.beginFrame(label: "Frame \(frame.number)") else { return .skippedBusy }
        defer { commit(frameCommands, to: target) }
        return try encode(frame, slot: frameCommands.slot, target: target, commandBuffer: frameCommands.buffer)
    }

    /// Commits a frame with everything it reads resident and alive, presenting the target's drawable if it
    /// gave one. Runs even when encoding failed, so the slot always comes back.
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

    /// The 2D layer alone over black, at this renderer's canvas: the console and menus while no level is shown.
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

    /// The camera, projection and render scale of a frame.
    func frameView(camera: Camera, intermission: Bool, targets: SceneTargets) -> FrameView {
        let projection = ViewProjection(
            viewSize: settings.viewSize, fieldOfView: canvas.adaptedFieldOfView(camera.fieldOfView.x),
            intermission: intermission, screen: canvas,
            statusBarLines: display.hudStyle.viewFillsScreen ? 0 : nil)
        let orientation = ViewOrientation(camera: camera, screenEdges: projection.screenEdges)
        let scale = SIMD2(Float(targets.width) / Float(canvas.width), Float(targets.height) / Float(canvas.height))
        return FrameView(camera: camera, orientation: orientation, projection: projection, renderScale: scale)
    }

    /// The 2D layer for a layout: WinQuake's 320 by 200 in a 4:3 picture, or, filling the window, square pixels
    /// at a whole-number scale, no larger than the software tables allow.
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

    /// The render size the resolution setting asks for on this layout.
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
    func prepareTargets(for layout: PresentationLayout) throws(MetalRendererError) {
        canvas = canvasGeometry(for: layout)
        let size = renderSize(for: layout)
        if let targets, targets.matches(width: size.width, height: size.height, isReadable: keepsTargets) { return }
        targets = try SceneTargets(
            device: device, width: size.width, height: size.height, isReadable: keepsTargets)
    }

    /// Uploads a new level's brush models, releasing the previous level's.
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
