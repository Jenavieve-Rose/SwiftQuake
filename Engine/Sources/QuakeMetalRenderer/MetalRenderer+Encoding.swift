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
        commandBuffer: any MTLCommandBuffer
    ) {
        let pass = targets.scenePass(clearColor: settings.clearColor)
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.label = "3D view"
        let viewport = Self.viewport(of: view)
        encoder.setViewport(viewport)
        encoder.setScissorRect(Self.scissor(viewport, targets: targets))
        encoder.setFrontFacing(ClipSpace.frontFaceWinding)
        encoder.setCullMode(.back)
        encoder.setDepthStencilState(pipelines.depthLess)
        encodeBrushes(plan, arena: arena, encoder: encoder)
        encodeModels(plan, viewport: viewport, arena: arena, encoder: encoder)
        if plan.particleCount > 0 {
            encoder.setRenderPipelineState(pipelines.particle)
            encoder.setDepthStencilState(pipelines.depthLessEqual)
            encoder.setVertexBuffer(arena.buffer, offset: plan.particleOffset, index: 0)
            encoder.setVertexBuffer(arena.buffer, offset: plan.sceneOffset, index: 1)
            encoder.drawPrimitives(type: .point, vertexStart: 0, vertexCount: plan.particleCount)
        }
        encoder.endEncoding()
    }

    private func encodeBrushes(_ plan: FramePlan, arena: UploadArena, encoder: any MTLRenderCommandEncoder) {
        encoder.setRenderPipelineState(pipelines.world)
        let buffer = arena.buffer
        encoder.setFragmentBuffer(buffer, offset: plan.stylesOffset, index: 5)
        encoder.setFragmentBuffer(colormap, offset: 0, index: 6)
        encoder.setFragmentBuffer(buffer, offset: plan.lightsOffset, index: 7)
        encoder.setFragmentBuffer(buffer, offset: plan.sceneOffset, index: 8)
        encoder.setFragmentBuffer(buffer, offset: plan.skyOffset, index: 9)
        encoder.setFragmentBuffer(surfaceRipple, offset: 0, index: 10)
        for draw in plan.brushDraws {
            let brush = draw.brush
            encoder.setVertexBuffer(brush.vertices, offset: 0, index: 0)
            encoder.setVertexBuffer(buffer, offset: draw.drawOffset, index: 1)
            encoder.setFragmentBuffer(brush.faces, offset: 0, index: 0)
            encoder.setFragmentBuffer(buffer, offset: draw.frameOffset, index: 1)
            encoder.setFragmentBuffer(brush.textures, offset: 0, index: 2)
            encoder.setFragmentBuffer(brush.texels, offset: 0, index: 3)
            encoder.setFragmentBuffer(brush.lighting, offset: 0, index: 4)
            encoder.setFragmentBuffer(buffer, offset: draw.drawOffset, index: 11)
            encoder.drawIndexedPrimitives(
                type: .triangle, indexCount: draw.indexCount, indexType: .uint32, indexBuffer: buffer,
                indexBufferOffset: draw.indexOffset)
        }
    }

    private func encodeModels(
        _ plan: FramePlan, viewport: MTLViewport, arena: UploadArena, encoder: any MTLRenderCommandEncoder
    ) {
        encoder.setFragmentBuffer(colormap, offset: 0, index: 6)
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
            encoder.setVertexBuffer(arena.buffer, offset: draw.vertexOffset, index: 0)
            encoder.setVertexBuffer(arena.buffer, offset: draw.uniformOffset, index: 1)
            encoder.setFragmentBuffer(draw.texels, offset: 0, index: 0)
            encoder.setFragmentBuffer(arena.buffer, offset: draw.uniformOffset, index: 1)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: draw.vertexCount)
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
                        for index in 0..<dark.count where dark[index] == light[index] {
                            values[index] = UInt16(dark[index])
                        }
                        return
                    }
                    bareDark.withUnsafeBufferPointer { bareDark in
                        bareLight.withUnsafeBufferPointer { bareLight in
                            for index in 0..<dark.count where dark[index] == light[index] {
                                let see = bareDark[index] == bareLight[index] ? 0 : 512
                                values[index] = UInt16(see) + UInt16(dark[index])
                            }
                        }
                    }
                }
            }
        }
        return values
    }

    /// The compose pass: the 2D layer over the (warped) view, into the screen of indices.
    func encodeCompose(
        _ layer: ScreenLayer, targets: SceneTargets, arena: UploadArena, commandBuffer: any MTLCommandBuffer
    ) {
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: targets.composePass()) else { return }
        encoder.label = "2D layer"
        encoder.setRenderPipelineState(pipelines.compose)
        encoder.setFragmentTexture(targets.index, index: 0)
        encoder.setFragmentBuffer(arena.buffer, offset: layer.overlayOffset, index: 0)
        encoder.setFragmentBuffer(screenRipple, offset: 0, index: 1)
        encoder.setFragmentBuffer(arena.buffer, offset: layer.uniformsOffset, index: 2)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    /// The present pass, with the drawable asked for only now: the screen through the palette, letterboxed.
    func encodePresent(
        palette: [UInt8], layout: PresentationLayout, arena: UploadArena, targets: SceneTargets,
        target: any PresentationTarget, commandBuffer: any MTLCommandBuffer
    ) throws(MetalRendererError) -> FrameOutcome {
        var colors = palette
        if colors.count < 768 { colors += [UInt8](repeating: 0, count: 768 - colors.count) }
        let paletteOffset = try arena.append(Array(colors.prefix(768)))
        guard let texture = target.nextTexture() else { return .noDrawable }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            throw .unavailable("a presentation encoder")
        }
        encoder.label = "Palette"
        let image = layout.imageRect
        encoder.setScissorRect(
            MTLScissorRect(
                x: max(image.x, 0), y: max(image.y, 0), width: min(image.width, texture.width - max(image.x, 0)),
                height: min(image.height, texture.height - max(image.y, 0))))
        encoder.setRenderPipelineState(pipelines.present)
        encoder.setFragmentTexture(targets.screen, index: 0)
        encoder.setFragmentTexture(targets.veil, index: 1)
        encoder.setFragmentBuffer(arena.buffer, offset: paletteOffset, index: 0)
        var rect = SIMD4(Float(image.x), Float(image.y), Float(image.width), Float(image.height))
        encoder.setFragmentBytes(&rect, length: MemoryLayout<SIMD4<Float>>.size, index: 1)
        var alpha = min(max(display.statusBarAlpha, 0), 1)
        encoder.setFragmentBytes(&alpha, length: MemoryLayout<Float>.size, index: 2)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        target.present(with: commandBuffer)
        return .rendered
    }
}
