// SPDX-License-Identifier: GPL-2.0-or-later
// The passes follow id Software's WinQuake r_main.c (R_RenderView_'s drawing order), screen.c
// (SCR_UpdateScreen: the 2D layer drawn over the view), d_scan.c (D_WarpScreen) and vid_win.c (VID_Update).
import Metal
import QuakeAssets
import QuakeClient
import QuakeSoftwareRenderer

/// The 2D layer and screen uniforms a frame's compose pass reads.
struct ScreenLayer {
    let overlayOffset: Int
    let uniformsOffset: Int
}

extension MetalRenderer {
    /// The scene pass: brush models, alias models and sprites, the weapon, then particles.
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

    /// A scene render pass with the argument tables, winding, culling and depth test every scene draw shares.
    /// Metal 4 tracks no hazards itself: the barrier keeps this pass's writes behind the previous frame's
    /// compose pass, which reads the same index texture.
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

    /// The view rectangle in render pixels, with Metal's full depth range.
    static func viewport(of view: FrameView) -> MTLViewport {
        let rect = view.projection.rect
        let scale = view.renderScale
        return MTLViewport(
            originX: Double(Float(rect.x) * scale.x), originY: Double(Float(rect.y) * scale.y),
            width: Double(Float(rect.width) * scale.x), height: Double(Float(rect.height) * scale.y), znear: 0, zfar: 1)
    }

    static func scissor(_ viewport: MTLViewport, targets: SceneTargets) -> MTLScissorRect {
        let x = min(max(Int(viewport.originX.rounded()), 0), targets.width - 1)
        let y = min(max(Int(viewport.originY.rounded()), 0), targets.height - 1)
        return MTLScissorRect(
            x: x, y: y, width: max(min(Int(viewport.width.rounded()), targets.width - x), 1),
            height: max(min(Int(viewport.height.rounded()), targets.height - y), 1))
    }

    /// SCR_UpdateScreen's 2D layer, drawn by the software overlay over two backgrounds: where both drawings
    /// agree the layer drew that pixel, elsewhere it left the view showing (256). A translucent bar is drawn
    /// twice more without its backgrounds; pixels only the backgrounds drew are marked see-through (512 + index).
    /// The modern HUD's ammunition strips are see-through the same way, as vkQuake draws them at scr_sbaralpha.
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

    /// Render width and height, then the 2D layer's width and height.
    func canvasSize(scale: SIMD2<Float>) -> SIMD4<Int32> {
        SIMD4(
            Int32(Float(canvas.width) * scale.x), Int32(Float(canvas.height) * scale.y), Int32(canvas.width),
            Int32(canvas.height))
    }

    /// The 2D layer in compose values: an index the layer drew, 256 for none, 512 plus an index for a
    /// see-through background.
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

    /// The layer drawn over black and over white: where the two agree the layer drew that index, elsewhere
    /// nothing (256). With the bare pair (drawn without bar backgrounds), an index only the full pair has is a
    /// see-through background (512 plus the index). Nonisolated and closure-free: a closure made in this
    /// main-actor class checks its executor on every call, which cost more than the software span drawer
    /// once per pixel (Phase 10's Instruments run).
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

    /// The compose pass: the 2D layer over the (warped) view, into the screen of indices. It reads what the
    /// scene pass wrote, and writes what the previous frame's present pass read, so it waits for both.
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

    /// The present pass, with the drawable asked for only now: the screen through the palette, letterboxed.
    /// The drawable is shown when the frame is committed (`GPUCommands.commit`).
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
