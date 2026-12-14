// SPDX-License-Identifier: GPL-2.0-or-later
// What D_DrawSurfaces (WinQuake's d_edge.c) does with each surface, decided before any pixel is drawn so
// the drawing can run in bands of rows (ScreenBand.swift).

/// How one surface's spans are filled, and where each band starts in its span list.
///
/// The renderer makes one for each visible surface after the edges are scanned (`SoftwareRenderer+Surfaces`),
/// choosing a ``Kind`` and finding where the surface's spans enter each band of rows. Each band's worker then
/// calls ``draw(band:_:spans:sky:projection:turbulence:time:)`` on its own rows, so no two workers write the
/// same pixel.
///
/// ```swift
/// fills.append(SurfaceFill(kind: kind, gradients: gradients, first: first, spans: scan.spans, bands: bands))
/// ```
struct SurfaceFill: Sendable {
    /// What a surface's pixels are filled with.
    ///
    /// The renderer picks the kind from the surface's flags and, for a face, from the texture lookup. A
    /// textured face whose surface is still being built starts with an empty texture, which is replaced
    /// once the build finishes.
    ///
    /// ```swift
    /// kind = .textured(texture: cached.pixels, width: cached.width)
    /// ```
    enum Kind: Sendable {
        /// The background.
        case solid(UInt8)

        /// The sky, drawn from the view's axes.
        case sky(view: ViewOrientation)

        /// An ordinary lit face, whose texels come from a cached surface.
        case textured(texture: [UInt8], width: Int)

        /// A liquid face, whose texels ripple over time.
        case turbulent(texture: [UInt8])

        /// A face whose texture could not be found: only its depth is written.
        case depthOnly
    }

    /// How the surface's pixels are filled.
    var kind: Kind

    /// The gradients the pixels are textured with, which also give the depth.
    let gradients: SpanGradients

    /// For each band, the first span of the surface's list at or above the band's last row, or nil when no
    /// span reaches the band.
    let bandStarts: [Int?]

    /// Creates the fill for one surface.
    ///
    /// - Parameters:
    ///   - kind: How the surface's pixels are filled.
    ///   - gradients: The gradients the pixels are textured with, which also give the depth.
    ///   - first: The index in `spans` of the surface's first span, the one on its lowest row.
    ///   - spans: Every span of the frame; the surface's spans are linked through their `next` indexes.
    ///   - bands: The rows of each band, from the top of the screen down.
    init(kind: Kind, gradients: SpanGradients, first: Int, spans: [Span], bands: [Range<Int32>]) {
        self.kind = kind
        self.gradients = gradients
        bandStarts = Self.bandStarts(first: first, spans: spans, bands: bands)
    }

    /// Returns where each band starts in a surface's span list.
    ///
    /// The list runs from the last row to the first, so one walk finds every band's start: bands are taken
    /// from the bottom as the walk rises past each one's last row.
    ///
    /// - Parameters:
    ///   - first: The index in `spans` of the surface's first span, the one on its lowest row.
    ///   - spans: Every span of the frame; the surface's spans are linked through their `next` indexes.
    ///   - bands: The rows of each band, from the top of the screen down.
    /// - Returns: One entry for each band: the index of the first span at or above the band's last row, or
    ///   `nil` when the surface has no span that high.
    static func bandStarts(first: Int, spans: [Span], bands: [Range<Int32>]) -> [Int?] {
        var starts = [Int?](repeating: nil, count: bands.count)
        var band = bands.count - 1
        var current: Int? = first
        while let index = current, band >= 0 {
            let row = spans[index].v
            while band >= 0, row < bands[band].upperBound {
                starts[band] = index
                band -= 1
            }
            current = spans[index].next
        }
        return starts
    }

    /// Fills this surface's spans in `band`: the pixels, then the depth.
    ///
    /// Nothing is drawn when no span of the surface reaches the band.
    ///
    /// - Parameters:
    ///   - index: The position of `band` in the list of bands the fill was created with.
    ///   - band: The rows to draw, with the screen and depth buffers.
    ///   - spans: Every span of the frame.
    ///   - sky: The sky layers, used when the surface is sky.
    ///   - projection: The view's projection, used when the surface is sky.
    ///   - turbulence: The ripple tables, used when the surface is liquid.
    ///   - time: The time in seconds, which sets the phase of a liquid's ripple.
    func draw(
        band index: Int, _ band: ScreenBand, spans: [Span], sky: SkyLayer, projection: ViewProjection,
        turbulence: TurbulenceTables, time: Double
    ) {
        guard let first = bandStarts[index] else { return }
        switch kind {
        case .solid(let color):
            SpanDrawing.drawSolid(spans: spans, first: first, color: color, into: band)
        case .sky(let view):
            sky.drawSpans(spans: spans, first: first, view: view, projection: projection, into: band)
        case .textured(let texture, let width):
            SpanDrawing.drawTextured(
                spans: spans, first: first, gradients: gradients, texture: texture, textureWidth: width, into: band)
        case .turbulent(let texture):
            TurbulentSpans.draw(
                spans: spans, first: first, gradients: gradients, texture: texture, tables: turbulence, time: time,
                into: band)
        case .depthOnly:
            break
        }
        SpanDrawing.drawDepth(spans: spans, first: first, gradients: gradients, into: band)
    }
}
