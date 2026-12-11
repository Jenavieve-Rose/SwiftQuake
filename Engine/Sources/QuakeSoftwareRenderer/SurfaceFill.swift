// SPDX-License-Identifier: GPL-2.0-or-later
// What D_DrawSurfaces (WinQuake's d_edge.c) does with each surface, decided before any pixel is drawn so
// the drawing can run in bands of rows (ScreenBand.swift).

/// How one surface's spans are filled, and where each band starts in its span list.
struct SurfaceFill: Sendable {
    enum Kind: Sendable {
        /// The background.
        case solid(UInt8)
        case sky(view: ViewOrientation)
        case textured(texture: [UInt8], width: Int)
        case turbulent(texture: [UInt8])
        /// A face whose texture could not be found: only its depth is written.
        case depthOnly
    }

    var kind: Kind
    /// The gradients the pixels are textured with, which also give the depth.
    let gradients: SpanGradients
    /// For each band, the first span of the surface's list at or above the band's last row, or nil when no
    /// span reaches the band.
    let bandStarts: [Int?]

    init(kind: Kind, gradients: SpanGradients, first: Int, spans: [Span], bands: [Range<Int32>]) {
        self.kind = kind
        self.gradients = gradients
        bandStarts = Self.bandStarts(first: first, spans: spans, bands: bands)
    }

    /// The list runs from the last row to the first, so one walk finds every band's start: bands are taken
    /// from the bottom as the walk rises past each one's last row.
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
