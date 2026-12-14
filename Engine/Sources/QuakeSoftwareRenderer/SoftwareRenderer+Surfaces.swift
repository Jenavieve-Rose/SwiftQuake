// SPDX-License-Identifier: GPL-2.0-or-later
// Drawing the scanned surfaces follows id Software's WinQuake d_edge.c (D_DrawSurfaces,
// D_MipLevelForScale) and d_init.c (basemip).
import QuakeClient

extension SoftwareRenderer {
    /// Scale thresholds for mip levels 1, 2 and 3 (`basemip` × `d_mipscale`).
    static let mipThresholds: [3 of Float] = [1.0, Float(0.5 * 0.8), Float(0.25 * 0.8)]
    /// Inverse depth of the background, behind everything (`-0.9`).
    static let backgroundDepth = Float(-0.9)

    /// Returns the mip level a surface is drawn at for a screen scale.
    ///
    /// This is `D_MipLevelForScale` (`d_edge.c`). The larger the scale, the nearer the surface and the
    /// smaller the mip level, which is the more detailed one. The scale is compared with ``mipThresholds``.
    ///
    /// ```swift
    /// let mipLevel = SoftwareRenderer.mipLevel(forScale: 0.3)  // 2
    /// ```
    ///
    /// - Parameter scale: The surface's nearest inverse depth times the projection's `scaleForMip` and the
    ///   face's texture mip adjustment.
    /// - Returns: A mip level from 0, the largest, to 3, the smallest.
    package static func mipLevel(forScale scale: Float) -> Int {
        if scale >= mipThresholds[0] { return 0 }
        if scale >= mipThresholds[1] { return 1 }
        if scale >= mipThresholds[2] { return 2 }
        return 3
    }

    /// Fills every surface's spans, then their depth (`D_DrawSurfaces`).
    ///
    /// Each surface's fill is worked out in surface order, building any lit surface it needs as WinQuake
    /// does; then the screen's bands fill them at once, each band its own rows (ScreenBand.swift). Opaque
    /// spans never overlap, so the order the bands run in does not change a pixel.
    func drawSurfaces() {
        let bands = IndexedFramebuffer.bands(for: projection.rect.y..<projection.rect.bottom)
        let fills = surfaceFills(bands: bands)
        let spans = scan.spans
        let sky = sky
        let projection = projection
        let turbulence = turbulence
        let time = time
        framebuffer.withBands(bands) { index, band in
            for fill in fills {
                fill.draw(
                    band: index, band, spans: spans, sky: sky, projection: projection, turbulence: turbulence,
                    time: time)
            }
        }
    }

    /// Returns how each surface that has spans is filled, in surface order.
    ///
    /// Surfaces that must be lit afresh are built together on every core once the list is made, then cached
    /// in the order WinQuake builds them.
    ///
    /// - Parameter bands: The row ranges the screen is split into; each fill keeps its spans by band.
    /// - Returns: One fill for each surface with spans, in surface order.
    private func surfaceFills(bands: [Range<Int32>]) -> [SurfaceFill] {
        let worldOrigin = view.transform(view.modelOrigin)
        var fills: [SurfaceFill] = []
        var builds: [(fill: Int, build: SurfaceBuild)] = []
        for index in SurfaceSlot.background..<scan.surfaceCount {
            let surface = scan.surfaces[index]
            guard let first = surface.spans else { continue }
            var gradients = SpanGradients(surface: surface)
            var kind = SurfaceFill.Kind.depthOnly
            if surface.flags.contains(.sky) {
                if !sky.isMade { sky.make() }
                kind = .sky(view: view)
            } else if surface.flags.contains(.background) {
                gradients = SpanGradients(surface: ScanSurface())
                gradients.inverseDepthOrigin = Self.backgroundDepth
                kind = .solid(settings.clearColor)
            } else {
                drawFace(
                    surface, gradients: &gradients, worldOrigin: worldOrigin,
                    turbulent: { _, texture in kind = .turbulent(texture: texture) },
                    textured: { _, lookup in
                        switch lookup {
                        case .cached(let cached):
                            kind = .textured(texture: cached.pixels, width: cached.width)
                        case .build(let build):
                            kind = .textured(texture: [], width: build.size.x)
                            builds.append((fills.count, build))
                        }
                    })
            }
            fills.append(SurfaceFill(kind: kind, gradients: gradients, first: first, spans: scan.spans, bands: bands))
        }
        let pixels = ProcessorCores.map(builds.map(\.build)) { $0.pixels() }
        for (index, pending) in builds.enumerated() {
            let cached = store(pending.build, pixels: pixels[index])
            fills[pending.fill].kind = .textured(texture: cached.pixels, width: cached.width)
        }
        return fills
    }

    /// Works out the span gradients for a face and hands over what it is textured from.
    ///
    /// A brush entity's face is textured in the entity's own frame, then the world axes come back. A liquid
    /// is drawn from its full-size texture, so `turbulent` is called; anything else is drawn from its lit
    /// surface in the cache, so `textured` is called. Neither is called when the face's brush is missing,
    /// or when a lit surface can't be looked up.
    ///
    /// - Parameters:
    ///   - surface: The scanned surface, whose face and entity are looked up.
    ///   - gradients: The span gradients, which the call overwrites for the face.
    ///   - worldOrigin: The view's origin transformed into view space, for a face of the world.
    ///   - turbulent: Called once for a liquid face, with the gradients and the texture's full-size pixels.
    ///   - textured: Called once for any other face, with the gradients and the cached surface or the build
    ///     that makes it.
    func drawFace(
        _ surface: ScanSurface, gradients: inout SpanGradients, worldOrigin: SIMD3<Float>,
        turbulent: (SpanGradients, [UInt8]) -> Void, textured: (SpanGradients, SurfaceLookup) -> Void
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
            turbulent(gradients, brush.tables.textures[face.textureIndex].mipLevels.first ?? [])
        } else {
            let scale =
                surface.nearInverseDepth * projection.scaleForMip * brush.tables.mipAdjust[face.textureInfoIndex]
            let mipLevel = Self.mipLevel(forScale: scale)
            if let cached = surfaceLookup(surface.face, mipLevel: mipLevel, entityFrame: entityFrame) {
                gradients.calculate(
                    surface: face, textureVectors: vectors, mipLevel: mipLevel, view: view, projection: projection,
                    transformedOrigin: transformedOrigin)
                textured(gradients, cached)
            }
        }
        if surface.isInSubmodel { view.restoreBase(screenEdges: projection.screenEdges) }
    }
}
