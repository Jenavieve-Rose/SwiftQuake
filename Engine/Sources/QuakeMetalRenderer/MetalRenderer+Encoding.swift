// SPDX-License-Identifier: GPL-2.0-or-later
// The passes follow id Software's WinQuake r_main.c (R_RenderView_'s drawing order), screen.c
// (SCR_UpdateScreen: the 2D layer drawn over the view), d_scan.c (D_WarpScreen) and vid_win.c (VID_Update).
import Metal
import QuakeAssets
import QuakeClient
import QuakeSoftwareRenderer

/// The 2D layer and screen uniforms a frame's compose pass reads.
///
/// ``MetalRenderer/composeLayer(_:view:arena:)`` and ``MetalRenderer/renderScreen(_:palette:to:)`` copy the
/// two records into the frame's ``UploadArena`` and keep their offsets here.
/// ``MetalRenderer/encodeCompose(_:targets:arena:commandBuffer:)`` and
/// ``MetalRenderer/encodePresent(_:palette:layout:arena:targets:target:commandBuffer:)`` bind the arena at
/// these offsets.
///
/// ```swift
/// let screen = ScreenLayer(
///     overlayOffset: try arena.append(layer),
///     uniformsOffset: try arena.append(uniforms))
/// ```
struct ScreenLayer {
    /// The byte offset in the frame's arena of the 2D layer: one `UInt16` for each pixel, as
    /// ``MetalRenderer/drawLayer(_:lines:viewRect:)`` returns them.
    let overlayOffset: Int

    /// The byte offset in the frame's arena of the frame's `ScreenUniforms`.
    let uniformsOffset: Int
}

extension MetalRenderer {
    /// Encodes the scene pass: brush models, alias models and sprites, the weapon, then particles.
    ///
    /// The pass draws into the index, object and depth targets. The brush and model draws use the offsets
    /// the plan recorded into `arena`; the particles are drawn last, as points, with the depth test on.
    /// Nothing is encoded if the command buffer can't make a render encoder.
    ///
    /// - Parameters:
    ///   - plan: The frame's draws and the arena offsets of their data.
    ///   - view: The frame's camera, projection and render scale.
    ///   - level: The level whose brush models are drawn. Unused here: each brush draw carries its own buffers.
    ///   - arena: The frame's upload arena, which holds everything `plan` points at.
    ///   - targets: The render targets the pass draws into.
    ///   - commandBuffer: The command buffer to encode into.
    func encodeScene(
        _ plan: FramePlan, view: FrameView, level: LevelResources, arena: UploadArena, targets: SceneTargets,
        commandBuffer: any MTL4CommandBuffer
    ) {
        let pass = targets.scenePass(clearColor: settings.clearColor)
        guard let encoder = beginScenePass(pass, label: "3D view", commandBuffer: commandBuffer) else { return }
        let viewport = Self.viewport(of: view)
        encoder.setViewport(viewport)
        encoder.setScissorRect(Self.scissor(viewport, targets: targets))
        encodeBrushes(plan, arena: arena, encoder: encoder)
        encodeModels(plan, viewport: viewport, arena: arena, encoder: encoder)
        if plan.particleCount > 0 {
            encoder.setRenderPipelineState(pipelines.particle)
            encoder.setDepthStencilState(pipelines.depthLessEqual)
            vertexArguments.bind(arena.buffer, offset: plan.particleOffset, at: 0)
            vertexArguments.bind(arena.buffer, offset: plan.sceneOffset, at: 1)
            encoder.drawPrimitives(primitiveType: .point, vertexStart: 0, vertexCount: plan.particleCount)
        }
        encoder.endEncoding()
    }

    /// Returns a render encoder for `pass`, set up with the state every scene draw shares.
    ///
    /// The state is the vertex and fragment argument tables, the front-face winding, back-face culling and
    /// the less-than depth test. Metal 4 tracks no hazards itself: the barrier keeps this pass's writes
    /// behind the previous frame's compose pass, which reads the same index texture.
    ///
    /// - Parameters:
    ///   - pass: The render pass to begin.
    ///   - label: The name the encoder shows in a GPU capture.
    ///   - commandBuffer: The command buffer to encode into.
    /// - Returns: The encoder, or `nil` if the command buffer can't make one.
    func beginScenePass(_ pass: MTL4RenderPassDescriptor, label: String, commandBuffer: any MTL4CommandBuffer)
        -> (any MTL4RenderCommandEncoder)?
    {
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encoder.label = label
        encoder.barrier(afterQueueStages: .fragment, beforeStages: [.vertex, .fragment], visibilityOptions: .device)
        encoder.setArgumentTable(vertexArguments, stages: .vertex)
        encoder.setArgumentTable(fragmentArguments, stages: .fragment)
        encoder.setFrontFacing(ClipSpace.frontFaceWinding)
        encoder.setCullMode(.back)
        encoder.setDepthStencilState(pipelines.depthLess)
        return encoder
    }

    /// Encodes one indexed draw for each brush model in the plan, with the world pipeline.
    ///
    /// The light styles, colormap, dynamic lights, scene uniforms, sky and surface ripple are bound once; the
    /// model's own buffers and its per-draw and per-frame records are bound before each draw.
    ///
    /// - Parameters:
    ///   - plan: The frame's brush draws and the arena offsets of the data they share.
    ///   - arena: The frame's upload arena.
    ///   - encoder: The scene pass's encoder.
    private func encodeBrushes(_ plan: FramePlan, arena: UploadArena, encoder: any MTL4RenderCommandEncoder) {
        encoder.setRenderPipelineState(pipelines.world)
        let buffer = arena.buffer
        let fragment = fragmentArguments
        fragment.bind(buffer, offset: plan.stylesOffset, at: 5)
        fragment.bind(colormap, at: 6)
        fragment.bind(buffer, offset: plan.lightsOffset, at: 7)
        fragment.bind(buffer, offset: plan.sceneOffset, at: 8)
        fragment.bind(buffer, offset: plan.skyOffset, at: 9)
        fragment.bind(surfaceRipple, at: 10)
        for draw in plan.brushDraws {
            let brush = draw.brush
            vertexArguments.bind(brush.vertices, at: 0)
            vertexArguments.bind(buffer, offset: draw.drawOffset, at: 1)
            fragment.bind(brush.faces, at: 0)
            fragment.bind(buffer, offset: draw.frameOffset, at: 1)
            fragment.bind(brush.textures, at: 2)
            fragment.bind(brush.texels, at: 3)
            fragment.bind(brush.lighting, at: 4)
            fragment.bind(buffer, offset: draw.drawOffset, at: 11)
            encoder.drawIndexedPrimitives(
                primitiveType: .triangle, indexCount: draw.indexCount, indexType: .uint32,
                indexBuffer: buffer.gpuAddress + UInt64(draw.indexOffset),
                indexBufferLength: draw.indexCount * MemoryLayout<UInt32>.stride)
        }
    }

    /// Encodes the alias model, view weapon and sprite draws in the plan, in plan order.
    ///
    /// Alias models and the weapon cull back faces; sprites don't. The weapon is drawn with a smaller depth
    /// range (``ClipSpace/viewWeaponDepthRange``) so it never sinks into a wall. The viewport is restored
    /// afterwards.
    ///
    /// - Parameters:
    ///   - plan: The frame's model draws.
    ///   - viewport: The scene's viewport, which each draw starts from and which is restored at the end.
    ///   - arena: The frame's upload arena.
    ///   - encoder: The scene pass's encoder.
    private func encodeModels(
        _ plan: FramePlan, viewport: MTLViewport, arena: UploadArena, encoder: any MTL4RenderCommandEncoder
    ) {
        fragmentArguments.bind(colormap, at: 6)
        for draw in plan.modelDraws {
            var depthRange = viewport
            switch draw.kind {
            case .alias:
                encoder.setRenderPipelineState(pipelines.model)
                encoder.setCullMode(.back)
            case .weapon:
                encoder.setRenderPipelineState(pipelines.model)
                encoder.setCullMode(.back)
                depthRange.zfar = Double(ClipSpace.viewWeaponDepthRange)
            case .sprite:
                encoder.setRenderPipelineState(pipelines.sprite)
                encoder.setCullMode(.none)
            }
            encoder.setViewport(depthRange)
            vertexArguments.bind(arena.buffer, offset: draw.vertexOffset, at: 0)
            vertexArguments.bind(arena.buffer, offset: draw.uniformOffset, at: 1)
            fragmentArguments.bind(draw.texels, at: 0)
            fragmentArguments.bind(arena.buffer, offset: draw.uniformOffset, at: 1)
            encoder.drawPrimitives(primitiveType: .triangle, vertexStart: 0, vertexCount: draw.vertexCount)
        }
        encoder.setViewport(viewport)
    }

    /// Returns the view rectangle in render pixels, with Metal's full depth range.
    ///
    /// - Parameter view: The frame's view, whose projection rectangle is in 2D layer pixels and whose render
    ///   scale converts those to render pixels.
    /// - Returns: The viewport, with a depth range of 0 to 1.
    static func viewport(of view: FrameView) -> MTLViewport {
        let rect = view.projection.rect
        let scale = view.renderScale
        return MTLViewport(
            originX: Double(Float(rect.x) * scale.x), originY: Double(Float(rect.y) * scale.y),
            width: Double(Float(rect.width) * scale.x), height: Double(Float(rect.height) * scale.y), znear: 0, zfar: 1)
    }

    /// Returns `viewport` as a scissor rectangle that lies inside the render targets.
    ///
    /// The origin is rounded and clamped to the targets, and the size is clamped to what remains, at least
    /// one pixel each way.
    ///
    /// - Parameters:
    ///   - viewport: The viewport to convert, in render pixels.
    ///   - targets: The render targets whose size limits the rectangle.
    /// - Returns: The scissor rectangle.
    static func scissor(_ viewport: MTLViewport, targets: SceneTargets) -> MTLScissorRect {
        let x = min(max(Int(viewport.originX.rounded()), 0), targets.width - 1)
        let y = min(max(Int(viewport.originY.rounded()), 0), targets.height - 1)
        return MTLScissorRect(
            x: x, y: y, width: max(min(Int(viewport.width.rounded()), targets.width - x), 1),
            height: max(min(Int(viewport.height.rounded()), targets.height - y), 1))
    }

    /// Returns the frame's 2D layer and screen uniforms, copied into `arena`.
    ///
    /// The layer is SCR_UpdateScreen's, drawn by the software overlay over two backgrounds: where both
    /// drawings agree the layer drew that pixel, elsewhere it left the view showing (256). A translucent bar
    /// is drawn twice more without its backgrounds; pixels only the backgrounds drew are marked see-through
    /// (512 + index). The modern HUD's ammunition strips are see-through the same way, as vkQuake draws them
    /// at `scr_sbaralpha`.
    ///
    /// The uniforms hold the view rectangle and render size in render pixels, and the underwater warp: on
    /// when the settings allow it and the view's leaf is water or deeper.
    ///
    /// - Parameters:
    ///   - frame: The frame being drawn: its HUD, world and view leaf.
    ///   - view: The frame's view, which gives the view rectangle and render scale.
    ///   - arena: The frame's upload arena, which the layer and uniforms are appended to.
    /// - Returns: The arena offsets of the layer and the uniforms.
    /// - Throws: ``MetalRendererError`` when the arena is full.
    func composeLayer(_ frame: RenderFrame, view: FrameView, arena: UploadArena) throws(MetalRendererError)
        -> ScreenLayer
    {
        let lines = ViewProjection.statusBarLines(
            viewSize: settings.viewSize, intermission: frame.hud.intermission != nil)
        let layer = drawLayer(frame.hud, lines: lines, viewRect: view.projection.rect)
        let rect = view.projection.rect
        let scale = view.renderScale
        let contents =
            frame.world.map.leaves.indices.contains(frame.viewLeaf)
            ? frame.world.map.leaves[frame.viewLeaf].contents.rawValue : BSPContents.empty.rawValue
        let warps = settings.warpsUnderwater && contents <= BSPContents.water.rawValue
        let uniforms = ScreenUniforms(
            viewRect: SIMD4(
                Int32((Float(rect.x) * scale.x).rounded()), Int32((Float(rect.y) * scale.y).rounded()),
                Int32((Float(rect.width) * scale.x).rounded()), Int32((Float(rect.height) * scale.y).rounded())),
            renderSize: canvasSize(scale: scale),
            warp: SIMD4(
                warps ? 1 : 0, Int32(TurbulenceTables.phase(time: frame.hud.time)), Int32(rect.width),
                Int32(rect.height)))
        return ScreenLayer(overlayOffset: try arena.append(layer), uniformsOffset: try arena.append(uniforms))
    }

    /// Returns the sizes the compose shader needs, as render width and height, then the 2D layer's width and
    /// height.
    ///
    /// - Parameter scale: Render pixels per 2D layer pixel, in x and y.
    /// - Returns: A vector with the render width in `x`, the render height in `y`, the 2D layer's width in `z`
    ///   and its height in `w`, all in pixels.
    func canvasSize(scale: SIMD2<Float>) -> SIMD4<Int32> {
        SIMD4(
            Int32(Float(canvas.width) * scale.x), Int32(Float(canvas.height) * scale.y), Int32(canvas.width),
            Int32(canvas.height))
    }

    /// Returns the 2D layer in compose values, one for each pixel of the canvas.
    ///
    /// A value is the palette index the layer drew, 256 where it drew nothing, or 512 plus an index for a
    /// see-through background. The layer is drawn with the software overlay, more than once so that the
    /// differences show which pixels it really drew (see ``composeValues(dark:light:bareDark:bareLight:)``).
    ///
    /// - Parameters:
    ///   - hud: The HUD state to draw.
    ///   - lines: The status bar lines to adjust the layout by, as
    ///     `ViewProjection.statusBarLines(viewSize:intermission:)` gives them; 0 when nothing is reserved for
    ///     the bar.
    ///   - viewRect: The 3D view's rectangle in 2D layer pixels, or `nil` when there is no view.
    /// - Returns: The canvas's values in row order, ``canvas`` width times height of them.
    func drawLayer(_ hud: HUDState, lines: Int, viewRect: PixelRect?) -> [UInt16] {
        var layout = OverlayLayout()
        layout.hudStyle = display.hudStyle
        layout.centresMenusVertically = display.fillsWindow
        layout.viewRect = viewRect
        layout.crosshair = settings.crosshair
        overlay.layout = layout
        var dark = IndexedFramebuffer(width: canvas.width, height: canvas.height)
        var light = dark
        light.pixels = [UInt8](repeating: 255, count: light.pixels.count)
        var second = overlay
        var bare = overlay
        bare.layout.drawsBarBackgrounds = false
        overlay.draw(hud, lineAdjust: lines, notifyTime: settings.notifyTime, into: &dark)
        second.draw(hud, lineAdjust: lines, notifyTime: settings.notifyTime, into: &light)
        guard display.hudStyle != .classic, hud.intermission == nil else {
            return Self.composeValues(dark: dark.pixels, light: light.pixels)
        }
        var bareDark = IndexedFramebuffer(width: canvas.width, height: canvas.height)
        var bareLight = bareDark
        bareLight.pixels = light.pixels
        var bareSecond = bare
        bare.draw(hud, lineAdjust: lines, notifyTime: settings.notifyTime, into: &bareDark)
        bareSecond.draw(hud, lineAdjust: lines, notifyTime: settings.notifyTime, into: &bareLight)
        return Self.composeValues(
            dark: dark.pixels, light: light.pixels, bareDark: bareDark.pixels, bareLight: bareLight.pixels)
    }

    /// Returns the layer's compose values from drawings of it over black and over white.
    ///
    /// Where the two agree the layer drew that index, elsewhere nothing (256). With the bare pair (drawn
    /// without bar backgrounds), an index only the full pair has is a see-through background (512 plus the
    /// index). The function is nonisolated and closure-free: a closure made in this main-actor class checks
    /// its executor on every call, which cost more than the software span drawer once per pixel (Phase 10's
    /// Instruments run).
    ///
    /// - Parameters:
    ///   - dark: The layer drawn over palette index 0.
    ///   - light: The layer drawn over palette index 255; the same size as `dark`.
    ///   - bareDark: The layer drawn without bar backgrounds over index 0, or `nil` when no background is
    ///     see-through.
    ///   - bareLight: The same drawing over index 255; needed together with `bareDark`.
    /// - Returns: One value for each pixel of `dark`.
    nonisolated static func composeValues(
        dark: [UInt8], light: [UInt8], bareDark: [UInt8]? = nil, bareLight: [UInt8]? = nil
    ) -> [UInt16] {
        var values = [UInt16](repeating: 256, count: dark.count)
        values.withUnsafeMutableBufferPointer { values in
            dark.withUnsafeBufferPointer { dark in
                light.withUnsafeBufferPointer { light in
                    guard let bareDark, let bareLight else {
                        for index in 0..<dark.count {
                            let drawn = UInt16(truncatingIfNeeded: dark[index])
                            values[index] = dark[index] == light[index] ? drawn : 256
                        }
                        return
                    }
                    bareDark.withUnsafeBufferPointer { bareDark in
                        bareLight.withUnsafeBufferPointer { bareLight in
                            for index in 0..<dark.count {
                                let see: UInt16 = bareDark[index] == bareLight[index] ? 0 : 512
                                let drawn = see | UInt16(truncatingIfNeeded: dark[index])
                                values[index] = dark[index] == light[index] ? drawn : 256
                            }
                        }
                    }
                }
            }
        }
        return values
    }

    /// Encodes the compose pass: the 2D layer over the (warped) view, into the screen of indices.
    ///
    /// The pass reads what the scene pass wrote, and writes what the previous frame's present pass read, so
    /// it waits for both. It is encoded only when the targets are kept (``MetalRenderer/keepsTargets``);
    /// otherwise ``encodePresent(_:palette:layout:arena:targets:target:commandBuffer:)`` composes while it
    /// presents.
    ///
    /// - Parameters:
    ///   - layer: The arena offsets of the 2D layer and the screen uniforms.
    ///   - targets: The render targets, which give the index texture and the screen of indices.
    ///   - arena: The frame's upload arena.
    ///   - commandBuffer: The command buffer to encode into.
    func encodeCompose(
        _ layer: ScreenLayer, targets: SceneTargets, arena: UploadArena, commandBuffer: any MTL4CommandBuffer
    ) {
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: targets.composePass()) else { return }
        encoder.label = "2D layer"
        encoder.barrier(afterQueueStages: .fragment, beforeStages: .fragment, visibilityOptions: .device)
        encoder.setArgumentTable(fragmentArguments, stages: .fragment)
        encoder.setRenderPipelineState(pipelines.compose)
        fragmentArguments.bind(targets.index, at: 0)
        fragmentArguments.bind(arena.buffer, offset: layer.overlayOffset, at: 0)
        fragmentArguments.bind(screenRipple, at: 1)
        fragmentArguments.bind(arena.buffer, offset: layer.uniformsOffset, at: 2)
        encoder.drawPrimitives(primitiveType: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    /// Encodes the present pass: the screen through the palette, letterboxed, into the target's texture.
    ///
    /// The target's texture is asked for only now, as late as possible. The drawable is shown when the frame
    /// is committed (`GPUCommands.commit`). With kept targets the pass reads the composed screen; without
    /// them it composes the 2D layer over the index texture itself.
    ///
    /// - Parameters:
    ///   - layer: The arena offsets of the 2D layer and the screen uniforms.
    ///   - palette: The 256 colours as red, green and blue bytes; a shorter array is padded with black.
    ///   - layout: Where the image sits inside the target, in the target's pixels.
    ///   - arena: The frame's upload arena, which the palette, image rectangle and status bar alpha are
    ///     appended to.
    ///   - targets: The render targets that hold the index texture, and the screen when kept.
    ///   - target: The presentation target to draw into.
    ///   - commandBuffer: The command buffer to encode into.
    /// - Returns: ``FrameOutcome/rendered``, or ``FrameOutcome/noDrawable`` when the target has no texture.
    /// - Throws: ``MetalRendererError`` when the arena is full or the command buffer can't make an encoder.
    func encodePresent(
        _ layer: ScreenLayer, palette: [UInt8], layout: PresentationLayout, arena: UploadArena, targets: SceneTargets,
        target: any PresentationTarget, commandBuffer: any MTL4CommandBuffer
    ) throws(MetalRendererError) -> FrameOutcome {
        var colors = palette
        if colors.count < 768 { colors += [UInt8](repeating: 0, count: 768 - colors.count) }
        let paletteOffset = try arena.append(Array(colors.prefix(768)))
        let image = layout.imageRect
        let rectOffset = try arena.append(
            SIMD4(Float(image.x), Float(image.y), Float(image.width), Float(image.height)))
        let alphaOffset = try arena.append(min(max(display.statusBarAlpha, 0), 1))
        guard let texture = target.nextTexture() else { return .noDrawable }
        let pass = MTL4RenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            throw .unavailable("a presentation encoder")
        }
        encoder.label = "Palette"
        encoder.barrier(afterQueueStages: .fragment, beforeStages: .fragment, visibilityOptions: .device)
        encoder.setScissorRect(
            MTLScissorRect(
                x: max(image.x, 0), y: max(image.y, 0), width: min(image.width, texture.width - max(image.x, 0)),
                height: min(image.height, texture.height - max(image.y, 0))))
        encoder.setArgumentTable(fragmentArguments, stages: .fragment)
        if let screen = targets.screen, let veil = targets.veil {
            encoder.setRenderPipelineState(pipelines.present)
            fragmentArguments.bind(screen, at: 0)
            fragmentArguments.bind(veil, at: 1)
        } else {
            encoder.setRenderPipelineState(pipelines.composePresent)
            fragmentArguments.bind(targets.index, at: 0)
            fragmentArguments.bind(arena.buffer, offset: layer.overlayOffset, at: 3)
            fragmentArguments.bind(screenRipple, at: 4)
            fragmentArguments.bind(arena.buffer, offset: layer.uniformsOffset, at: 5)
        }
        fragmentArguments.bind(arena.buffer, offset: paletteOffset, at: 0)
        fragmentArguments.bind(arena.buffer, offset: rectOffset, at: 1)
        fragmentArguments.bind(arena.buffer, offset: alphaOffset, at: 2)
        encoder.drawPrimitives(primitiveType: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return .rendered
    }
}
