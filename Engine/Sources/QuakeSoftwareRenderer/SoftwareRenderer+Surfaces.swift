// SPDX-License-Identifier: GPL-2.0-or-later
// Drawing the scanned surfaces follows id Software's WinQuake d_edge.c (D_DrawSurfaces,
// D_MipLevelForScale) and d_init.c (basemip).
import QuakeClient

extension SoftwareRenderer {
    /// Scale thresholds for mip levels 1, 2 and 3 (`basemip` × `d_mipscale`).
    static let mipThresholds: [3 of Float] = [1.0, Float(0.5 * 0.8), Float(0.25 * 0.8)]
    /// Inverse depth of the background, behind everything (`-0.9`).
    static let backgroundDepth = Float(-0.9)

    /// D_MipLevelForScale.
    package static func mipLevel(forScale scale: Float) -> Int {
        if scale >= mipThresholds[0] { return 0 }
        if scale >= mipThresholds[1] { return 1 }
        if scale >= mipThresholds[2] { return 2 }
        return 3
    }

    /// D_DrawSurfaces: fills every surface's spans, then their depth.
    func drawSurfaces() {
        let worldOrigin = view.transform(view.modelOrigin)
        let rowWidth = framebuffer.width
        for index in SurfaceSlot.background..<surfaceCount {
            let surface = surfaces[index]
            guard let first = surface.spans else { continue }
            var gradients = SpanGradients(surface: surface)
            if surface.flags.contains(.sky) {
                if !sky.isMade { sky.make() }
                sky.drawSpans(
                    spans: spans, first: first, view: view, projection: projection, pixels: &framebuffer.pixels,
                    rowWidth: rowWidth)
            } else if surface.flags.contains(.background) {
                gradients = SpanGradients(surface: ScanSurface())
                gradients.inverseDepthOrigin = Self.backgroundDepth
                SpanDrawing.drawSolid(
                    spans: spans, first: first, color: settings.clearColor, pixels: &framebuffer.pixels,
                    rowWidth: rowWidth)
            } else {
                drawFaceSpans(surface, first: first, gradients: &gradients, worldOrigin: worldOrigin)
            }
            SpanDrawing.drawDepth(
                spans: spans, first: first, gradients: gradients, depth: &framebuffer.depth, rowWidth: rowWidth)
        }
    }

    // A brush entity's face is textured in the entity's own frame, then the world axes come back.
    private func drawFaceSpans(
        _ surface: ScanSurface, first: Int, gradients: inout SpanGradients, worldOrigin: SIMD3<Float>
    ) {
        guard let brush = world?.brushes[surface.face.brush] else { return }
        let face = brush.tables.surfaces[surface.face.surface]
        var transformedOrigin = worldOrigin
        var entityFrame = 0
        if surface.isInSubmodel {
            let entity = entities[surface.entity]
            entityFrame = entity.frame
            transformedOrigin = view.transform(view.origin - entity.origin)
            view.rotate(by: entity.angles, screenEdges: projection.screenEdges)
        }
        let vectors = brush.tables.textureVectors[face.textureInfoIndex]
        if face.flags.contains(.turbulent) {
            gradients.calculate(
                surface: face, textureVectors: vectors, mipLevel: 0, view: view, projection: projection,
                transformedOrigin: transformedOrigin)
            TurbulentSpans.draw(
                spans: spans, first: first, gradients: gradients,
                texture: brush.tables.textures[face.textureIndex].mipLevels.first ?? [], tables: turbulence,
                time: time, pixels: &framebuffer.pixels, rowWidth: framebuffer.width)
        } else {
            let scale =
                surface.nearInverseDepth * projection.scaleForMip * brush.tables.mipAdjust[face.textureInfoIndex]
            let mipLevel = Self.mipLevel(forScale: scale)
            if let cached = cachedSurface(surface.face, mipLevel: mipLevel, entityFrame: entityFrame) {
                gradients.calculate(
                    surface: face, textureVectors: vectors, mipLevel: mipLevel, view: view, projection: projection,
                    transformedOrigin: transformedOrigin)
                SpanDrawing.drawTextured(
                    spans: spans, first: first, gradients: gradients, texture: cached.pixels,
                    textureWidth: cached.width, pixels: &framebuffer.pixels, rowWidth: framebuffer.width)
            }
        }
        if surface.isInSubmodel { view.restoreBase(screenEdges: projection.screenEdges) }
    }
}
