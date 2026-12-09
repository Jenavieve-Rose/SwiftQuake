// SPDX-License-Identifier: GPL-2.0-or-later
// The frame follows id Software's WinQuake view.c (V_RenderView), r_main.c (R_RenderView_, R_SetupFrame) and
// screen.c (SCR_UpdateScreen): the 3D view, then the 2D layer over it, then the palette to the screen.
import Metal
import QuakeAssets
import QuakeClient
import QuakeSoftwareRenderer

/// How many pixels the GPU draws the 3D view with.
public enum RenderResolution: Sendable, Equatable {
    /// WinQuake's own 320 by 200, scaled up when shown: pixel for pixel what the software renderer draws.
    case classic
    /// One render pixel per device pixel of the image rectangle.
    case native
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
/// Up to `FrameSlots.count` frames are in flight. The CPU never waits for the GPU in a normal frame: a frame
/// that finds every slot busy is skipped. Only the read-back helpers wait, and they say so.
@MainActor
public final class MetalRenderer {
    public let device: any MTLDevice
    public let queue: any MTLCommandQueue
    public var settings = RendererSettings()
    public var resolution = RenderResolution.classic

    let pipelines: RenderPipelines
    let slots = FrameSlots()
    let arenas: [UploadArena]
    let colormap: any MTLBuffer
    let surfaceRipple: any MTLBuffer
    let screenRipple: any MTLBuffer
    var overlay: ScreenOverlay
    var targets: SceneTargets?
    /// The level being drawn; a new level replaces it and the old one's buffers go when its frames complete.
    private(set) var level: LevelResources?
    /// The view rectangle of the last frame, in 320 by 200 screen pixels.
    public private(set) var viewRect = PixelRect(x: 0, y: 0, width: 0, height: 0)
    /// The last committed frame's command buffer, for tools that need to wait on it.
    var lastCommandBuffer: (any MTLCommandBuffer)?

    public init(assets: GameAssets, device: (any MTLDevice)? = nil) throws(MetalRendererError) {
        guard let device = device ?? MTLCreateSystemDefaultDevice() else { throw .unavailable("a GPU") }
        guard let queue = device.makeCommandQueue() else { throw .unavailable("a command queue") }
        queue.label = "SwiftQuake frames"
        self.device = device
        self.queue = queue
        pipelines = try RenderPipelines(device: device)
        var arenas: [UploadArena] = []
        for _ in 0..<FrameSlots.count { arenas.append(try UploadArena(device: device)) }
        self.arenas = arenas
        colormap = try device.makeSharedBuffer(assets.colormap.table, label: "Colormap")
        let tables = TurbulenceTables()
        surfaceRipple = try device.makeSharedBuffer(tables.surface, label: "Surface ripple")
        screenRipple = try device.makeSharedBuffer(
            tables.screen.map { Int32(truncatingIfNeeded: $0) }, label: "Screen ripple")
        do {
            overlay = ScreenOverlay(pictures: try PictureLibrary(assets: assets))
        } catch {
            throw .unavailable("the 2D layer's pictures: \(error)")
        }
    }

    /// Bytes the current level holds on the GPU.
    public var levelByteCount: Int { level?.byteCount ?? 0 }

    /// Frames the GPU has not finished yet.
    public var framesInFlight: Int { slots.inFlightCount }

    /// Draws `frame` and shows it on `target`.
    @discardableResult
    public func render(_ frame: RenderFrame, to target: any PresentationTarget) throws(MetalRendererError)
        -> FrameOutcome
    {
        guard let slot = slots.acquire() else { return .skippedBusy }
        guard let commandBuffer = queue.makeCommandBuffer() else {
            slots.release(slot)
            throw .unavailable("a command buffer")
        }
        commandBuffer.label = "Frame \(frame.number)"
        let slotsToRelease = slots
        commandBuffer.addCompletedHandler { _ in slotsToRelease.release(slot) }
        let outcome: FrameOutcome
        do {
            outcome = try encode(frame, slot: slot, target: target, commandBuffer: commandBuffer)
        } catch {
            commandBuffer.commit()
            throw error
        }
        commandBuffer.commit()
        lastCommandBuffer = commandBuffer
        return outcome
    }

    private func encode(
        _ frame: RenderFrame, slot: Int, target: any PresentationTarget, commandBuffer: any MTLCommandBuffer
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
        encodeCompose(screen, targets: targets, arena: arena, commandBuffer: commandBuffer)
        return try encodePresent(
            palette: frame.palette, layout: layout, arena: arena, targets: targets, target: target,
            commandBuffer: commandBuffer)
    }

    /// The camera, projection and render scale of a frame.
    func frameView(camera: Camera, intermission: Bool, targets: SceneTargets) -> FrameView {
        let projection = ViewProjection(
            viewSize: settings.viewSize, fieldOfView: camera.fieldOfView.x, intermission: intermission)
        let orientation = ViewOrientation(camera: camera, screenEdges: projection.screenEdges)
        let scale = SIMD2(
            Float(targets.width) / Float(ViewProjection.screenWidth),
            Float(targets.height) / Float(ViewProjection.screenHeight))
        return FrameView(camera: camera, orientation: orientation, projection: projection, renderScale: scale)
    }

    /// The render size the resolution setting asks for on this layout.
    func renderSize(for layout: PresentationLayout) -> (width: Int, height: Int) {
        switch resolution {
        case .classic: (ViewProjection.screenWidth, ViewProjection.screenHeight)
        case .native: (max(layout.imageRect.width, 1), max(layout.imageRect.height, 1))
        }
    }

    /// Rebuilds the scene targets when the render size changes (a resize or a resolution switch).
    func prepareTargets(for layout: PresentationLayout) throws(MetalRendererError) {
        let size = renderSize(for: layout)
        if let targets, targets.matches(width: size.width, height: size.height) { return }
        targets = try SceneTargets(device: device, width: size.width, height: size.height)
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
