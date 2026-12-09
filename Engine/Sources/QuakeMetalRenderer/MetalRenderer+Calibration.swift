// SPDX-License-Identifier: GPL-2.0-or-later
// The calibration room checks `ClipSpace` against WinQuake's own projection (r_misc.c R_SetupFrame): flat
// panels of one palette index each, drawn through the same scene, compose and present passes as a game frame.
import Metal
import QuakeClient
import QuakeSoftwareRenderer

/// A flat four-cornered panel of the calibration room. Its front is the side from which the corners turn
/// counter-clockwise; seen from behind it is culled.
public struct CalibrationPanel: Sendable {
    public let corners: [4 of SIMD3<Float>]
    public let index: UInt8
    public let object: ObjectID

    public init(corners: [4 of SIMD3<Float>], index: UInt8, object: ObjectID) {
        self.corners = corners
        self.index = index
        self.object = object
    }
}

extension MetalRenderer {
    /// Draws the panels from `camera` with no level, no 2D layer and no warp, then shows them through
    /// `palette`.
    @discardableResult
    public func renderCalibration(
        _ panels: [CalibrationPanel], camera: Camera, palette: [UInt8], to target: any PresentationTarget
    ) throws(MetalRendererError) -> FrameOutcome {
        guard let slot = slots.acquire() else { return .skippedBusy }
        guard let commandBuffer = queue.makeCommandBuffer() else {
            slots.release(slot)
            throw .unavailable("a command buffer")
        }
        commandBuffer.label = "Calibration"
        let slotsToRelease = slots
        commandBuffer.addCompletedHandler { _ in slotsToRelease.release(slot) }
        defer {
            commandBuffer.commit()
            lastCommandBuffer = commandBuffer
        }
        let arena = arenas[slot]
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
                [UInt16](repeating: 256, count: ViewProjection.screenWidth * ViewProjection.screenHeight)),
            uniformsOffset: try arena.append(calibrationScreen(view)))
        encodeCompose(layer, targets: targets, arena: arena, commandBuffer: commandBuffer)
        return try encodePresent(
            palette: palette, layout: target.layout, arena: arena, targets: targets, target: target,
            commandBuffer: commandBuffer)
    }

    // The panels' triangles, then the scene uniforms (only the camera matters); returns their offsets.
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

    private func encodeCalibration(
        _ offsets: (vertices: Int, scene: Int), vertexCount: Int, view: FrameView, arena: UploadArena,
        targets: SceneTargets, commandBuffer: any MTLCommandBuffer
    ) {
        guard
            let encoder = commandBuffer.makeRenderCommandEncoder(
                descriptor: targets.scenePass(clearColor: settings.clearColor))
        else { return }
        encoder.label = "Calibration room"
        let viewport = Self.viewport(of: view)
        encoder.setViewport(viewport)
        encoder.setScissorRect(Self.scissor(viewport, targets: targets))
        encoder.setFrontFacing(ClipSpace.frontFaceWinding)
        encoder.setCullMode(.back)
        encoder.setDepthStencilState(pipelines.depthLess)
        encoder.setRenderPipelineState(pipelines.calibration)
        encoder.setVertexBuffer(arena.buffer, offset: offsets.vertices, index: 0)
        encoder.setVertexBuffer(arena.buffer, offset: offsets.scene, index: 1)
        if vertexCount > 0 { encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertexCount) }
        encoder.endEncoding()
    }

    private func calibrationScreen(_ view: FrameView) -> ScreenUniforms {
        let viewport = Self.viewport(of: view)
        let scale = view.renderScale
        return ScreenUniforms(
            viewRect: SIMD4(
                Int32(viewport.originX.rounded()), Int32(viewport.originY.rounded()), Int32(viewport.width.rounded()),
                Int32(viewport.height.rounded())),
            renderSize: SIMD4(
                Int32(Float(ViewProjection.screenWidth) * scale.x), Int32(Float(ViewProjection.screenHeight) * scale.y),
                Int32(ViewProjection.screenWidth), Int32(ViewProjection.screenHeight)),
            warp: .zero)
    }
}
