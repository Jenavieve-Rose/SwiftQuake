// SPDX-License-Identifier: GPL-2.0-or-later
// Span filling follows id Software's WinQuake d_scan.c (D_DrawSpans8, D_DrawZSpans) and d_edge.c
// (D_DrawSolidSurface).
import QuakeFoundation

/// Fills the spans of one surface into the screen: textured with perspective correction every 8 pixels,
/// solid, or into the depth buffer.
///
/// A span is a run of pixels in one row, owned by one surface; a surface's spans form a linked list that
/// `SurfaceFill` walks to draw the surface. Every function here draws only the spans
/// that fall in one ``ScreenBand``, so the bands can be drawn at the same time. The type has no state and
/// is never created.
///
/// ```swift
/// SpanDrawing.drawTextured(
///     spans: spans, first: first, gradients: gradients, texture: pixels, textureWidth: width, into: band)
/// SpanDrawing.drawDepth(spans: spans, first: first, gradients: gradients, into: band)
/// ```
enum SpanDrawing {
    /// The number of pixels between perspective corrections.
    static let step: Int32 = 8

    /// The base-2 logarithm of ``step``: the shift that divides a span's length by it.
    static let stepShift: Int32 = 3

    /// Draws textured spans from a lit surface in the cache.
    ///
    /// This is `D_DrawSpans8` (`d_scan.c`). The pixel loops write through the band's buffers, checked once
    /// per span rather than once per pixel: the per-pixel checks cost about a fifth of a frame at the
    /// largest modes (Docs/performance.md). A texel outside the texture still reads as 0.
    ///
    /// - Parameters:
    ///   - spans: The frame's span pool.
    ///   - first: The index in `spans` of the surface's first span, or `nil` if it has none.
    ///   - gradients: The surface's texture gradients, from ``SpanGradients``.
    ///   - texture: The cached surface's pixels, row after row, one palette index each.
    ///   - textureWidth: The number of pixels in a row of `texture`.
    ///   - band: The band to draw into; spans outside its rows are skipped.
    static func drawTextured(
        spans: [Span], first: Int?, gradients: SpanGradients, texture: [UInt8], textureWidth: Int,
        into band: ScreenBand
    ) {
        texture.withUnsafeBufferPointer { texels in
            forEachSpan(spans, from: first, in: band) { span, start in
                var destination = start
                var walk = PerspectiveWalk(
                    u: span.u, v: span.v, count: span.count, gradients: gradients, step: step, stepShift: stepShift)
                repeat {
                    let run = walk.nextRun()
                    var s = walk.s
                    var t = walk.t
                    var pixelsLeft = run.count
                    repeat {
                        let texel = Int(s >> 16) + Int(t >> 16) * textureWidth
                        band.pixels[destination] = UInt(bitPattern: texel) < UInt(texels.count) ? texels[texel] : 0
                        destination += 1
                        s &+= run.sStep
                        t &+= run.tStep
                        pixelsLeft -= 1
                    } while pixelsLeft > 0
                    walk.endRun()
                } while walk.remaining > 0
            }
        }
    }

    /// Writes the inverse depth of every pixel of the spans into the band's depth buffer.
    ///
    /// This is `D_DrawZSpans` (`d_scan.c`). The depth is stepped along each span in 16.16 fixed point and
    /// stored as inverse depth times 0x8000, truncated to 16 bits.
    ///
    /// - Parameters:
    ///   - spans: The frame's span pool.
    ///   - first: The index in `spans` of the surface's first span, or `nil` if it has none.
    ///   - gradients: The surface's inverse-depth plane.
    ///   - band: The band to draw into; spans outside its rows are skipped.
    static func drawDepth(spans: [Span], first: Int?, gradients: SpanGradients, into band: ScreenBand) {
        let g = gradients
        let depthStep = Int32(saturating: g.inverseDepthStepU * Float(0x8000) * Float(0x10000))
        forEachSpan(spans, from: first, in: band) { span, start in
            let du = Float(span.u)
            let dv = Float(span.v)
            let inverseDepth = Double(g.inverseDepthOrigin + dv * g.inverseDepthStepV + du * g.inverseDepthStepU)
            var fixedDepth = Int32(saturating: inverseDepth * Double(0x8000) * Double(0x10000))
            for destination in start..<(start + Int(span.count)) {
                band.depth[destination] = Int16(truncatingIfNeeded: fixedDepth >> 16)
                fixedDepth &+= depthStep
            }
        }
    }

    /// Fills every pixel of the spans with one colour.
    ///
    /// This is `D_DrawSolidSurface` (`d_edge.c`); the background is drawn this way. A span of length 0
    /// still gets one pixel.
    ///
    /// - Parameters:
    ///   - spans: The frame's span pool.
    ///   - first: The index in `spans` of the surface's first span, or `nil` if it has none.
    ///   - color: The palette index to write.
    ///   - band: The band to draw into; spans outside its rows are skipped.
    static func drawSolid(spans: [Span], first: Int?, color: UInt8, into band: ScreenBand) {
        forEachSpan(spans, from: first, in: band) { span, start in
            for offset in 0..<Int(max(span.count, 1)) { band.pixels[start + offset] = color }
        }
    }

    /// Calls `body` with each span of a surface's list that lies in the band, and where it starts.
    ///
    /// A list runs from the last row scanned to the first (each new span is put at its head), so the walk
    /// stops at the first span above the band. A span that doesn't fit in the band's buffers is skipped.
    ///
    /// - Parameters:
    ///   - spans: The frame's span pool.
    ///   - first: The index in `spans` of the surface's first span, or `nil` if it has none.
    ///   - band: The band whose rows select the spans.
    ///   - body: Called once for each span in the band, in list order. Its arguments are the span and the
    ///     index in the band's pixel and depth buffers of the span's first pixel.
    @inline(__always)
    static func forEachSpan(
        _ spans: [Span], from first: Int?, in band: ScreenBand, _ body: (Span, Int) -> Void
    ) {
        var current = first
        while let index = current {
            let span = spans[index]
            guard span.v >= band.rows.lowerBound else { return }
            current = span.next
            guard span.v < band.rows.upperBound, let start = band.start(of: span) else { continue }
            body(span, start)
        }
    }
}
