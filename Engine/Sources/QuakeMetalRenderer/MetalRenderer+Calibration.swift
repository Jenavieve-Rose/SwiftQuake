// SPDX-License-Identifier: GPL-2.0-or-later
// The calibration room checks `ClipSpace` against WinQuake's own projection (r_misc.c R_SetupFrame): flat
// panels of one palette index each, drawn through the same scene, compose and present passes as a game frame.
import Metal
import QuakeClient
import QuakeSoftwareRenderer

/// A flat four-cornered panel of the calibration room.
///
/// Its front is the side from which the corners turn counter-clockwise; seen from behind it is culled.
///
/// A test passes a list of panels to ``MetalRenderer/renderCalibration(_:camera:palette:to:)``. Each panel is
/// drawn as two triangles (corners 0, 1, 2 and 0, 2, 3), so the corners should lie in one plane.
///
/// ```swift
/// let panel = CalibrationPanel(
///     corners: [[0, 0, 0], [64, 0, 0], [64, 64, 0], [0, 64, 0]], index: 15,
///     object: ObjectID(.calibrationPanel, 0))
/// ```
public struct CalibrationPanel: Sendable {
    /// The panel's four corners in world space, in order around its edge.
    public let corners: [4 of SIMD3<Float>]

    /// The palette index the panel is drawn in.
    public let index: UInt8

    /// The ID the panel writes to the object target, to check which panel covers each pixel.
    public let object: ObjectID

    /// Creates a panel.
    ///
    /// - Parameters:
    ///   - corners: The corners in world space, counter-clockwise as seen from the panel's front.
    ///   - index: The palette index the panel is drawn in.
    ///   - object: The object ID the panel writes.
    public init(corners: [4 of SIMD3<Float>], index: UInt8, object: ObjectID) {
        self.corners = corners
        self.index = index
        self.object = object
    }
}

extension MetalRenderer {
    /// Draws the panels from `camera` with no level, no 2D layer and no warp, then shows them through
    /// `palette`.
    ///
    /// The frame goes through the same scene, compose and present passes as a game frame, so tests can check
    /// `ClipSpace` and the screen passes against WinQuake's projection without loading a level. The 2D layer
    /// is a fully transparent overlay.
    ///
    /// ```swift
    /// try renderer.renderCalibration(panels, camera: camera, palette: palette, to: target) == .rendered
    /// ```
    ///
    /// - Parameters:
    ///   - panels: The panels to draw.
    ///   - camera: The viewpoint to draw them from.
    ///   - palette: The game's palette, to show the palette indices through.
    ///   - target: Where the picture is shown.
    /// - Returns: ``FrameOutcome/skippedBusy`` when every frame slot is in flight, and otherwise what the
    ///   present pass reports.
    /// - Throws: `MetalRendererError.unavailable` when the frame, the scene targets or a buffer can't be made.
    @discardableResult
    public func renderCalibration(
        _ panels: [CalibrationPanel], camera: Camera, palette: [UInt8], to target: any PresentationTarget
    ) throws(MetalRendererError) -> FrameOutcome {
        guard let frameCommands = try commands.beginFrame(label: "Calibration") else { return .skippedBusy }
        defer { commit(frameCommands, to: target) }
        let commandBuffer = frameCommands.buffer
        let arena = arenas[frameCommands.slot]
        arena.reset()
        try prepareTargets(for: target.layout)
        guard let targets else { throw .unavailable("render targets") }
        let view = frameView(camera: camera, intermission: false, targets: targets)
        let scene = try calibrationScene(panels, view: view, arena: arena)
        encodeCalibration(
            scene, vertexCount: panels.count * 6, view: view, arena: arena, targets: targets,
            commandBuffer: commandBuffer)
        let layer = ScreenLayer(
            overlayOffset: try arena.append(
                [UInt16](repeating: 256, count: canvas.width * canvas.height)),
            uniformsOffset: try arena.append(calibrationScreen(view)))
        if keepsTargets { encodeCompose(layer, targets: targets, arena: arena, commandBuffer: commandBuffer) }
        return try encodePresent(
            layer, palette: palette, layout: target.layout, arena: arena, targets: targets, target: target,
            commandBuffer: commandBuffer)
    }

    /// Writes the panels' triangles and the scene uniforms into the frame's upload arena.
    ///
    /// Only the camera matters in the scene uniforms; every other field is zero. With no panels, one
    /// zero vertex is written so the buffer isn't empty.
    ///
    /// - Parameters:
    ///   - panels: The panels to turn into triangles, six vertices each.
    ///   - view: The frame's view, which gives the camera and projection.
    ///   - arena: The frame's upload arena.
    /// - Returns: The arena offsets of the vertices and of the scene uniforms.
    /// - Throws: `MetalRendererError.unavailable` when the arena is full.
    private func calibrationScene(_ panels: [CalibrationPanel], view: FrameView, arena: UploadArena)
        throws(MetalRendererError) -> (vertices: Int, scene: Int)
    {
        var vertices: [CalibrationVertex] = []
        for panel in panels {
            let identity = SIMD4(UInt32(panel.index), panel.object.rawValue, 0, 0)
            for corner in [0, 1, 2, 0, 2, 3] {
                vertices.append(CalibrationVertex(position: SIMD4(panel.corners[corner], 1), identity: identity))
            }
        }
        let scene = SceneUniforms(
            worldToClip: ClipSpace.worldToClip(camera: view.camera, projection: view.projection),
            eye: SIMD4(view.camera.origin, 1), forward: .zero, right: .zero, up: .zero, sky: .zero, viewRect: .zero,
            settings: .zero)
        return (
            try arena.append(vertices.isEmpty ? [CalibrationVertex(position: .zero, identity: .zero)] : vertices),
            try arena.append(scene)
        )
    }

    /// Encodes the scene pass that draws the panels' triangles.
    ///
    /// - Parameters:
    ///   - offsets: The arena offsets that ``calibrationScene(_:view:arena:)`` returned.
    ///   - vertexCount: The number of vertices to draw.
    ///   - view: The frame's view, which gives the viewport.
    ///   - arena: The frame's upload arena, which the shaders read.
    ///   - targets: The scene targets the pass draws into.
    ///   - commandBuffer: The open command buffer of the frame.
    private func encodeCalibration(
        _ offsets: (vertices: Int, scene: Int), vertexCount: Int, view: FrameView, arena: UploadArena,
        targets: SceneTargets, commandBuffer: any MTL4CommandBuffer
    ) {
        let pass = targets.scenePass(clearColor: settings.clearColor)
        guard let encoder = beginScenePass(pass, label: "Calibration room", commandBuffer: commandBuffer) else {
            return
        }
        let viewport = Self.viewport(of: view)
        encoder.setViewport(viewport)
        encoder.setScissorRect(Self.scissor(viewport, targets: targets))
        encoder.setRenderPipelineState(pipelines.calibration)
        vertexArguments.bind(arena.buffer, offset: offsets.vertices, at: 0)
        vertexArguments.bind(arena.buffer, offset: offsets.scene, at: 1)
        if vertexCount > 0 {
            encoder.drawPrimitives(primitiveType: .triangle, vertexStart: 0, vertexCount: vertexCount)
        }
        encoder.endEncoding()
    }

    /// Returns the screen uniforms for the calibration frame, which has no warp.
    ///
    /// - Parameter view: The frame's view, which gives the viewport and render scale.
    /// - Returns: The view rectangle in pixels, the canvas size and a zero warp.
    private func calibrationScreen(_ view: FrameView) -> ScreenUniforms {
        let viewport = Self.viewport(of: view)
        let scale = view.renderScale
        return ScreenUniforms(
            viewRect: SIMD4(
                Int32(viewport.originX.rounded()), Int32(viewport.originY.rounded()), Int32(viewport.width.rounded()),
                Int32(viewport.height.rounded())),
            renderSize: canvasSize(scale: scale),
            warp: .zero)
    }
}
