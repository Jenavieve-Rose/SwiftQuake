// SPDX-License-Identifier: GPL-2.0-or-later
// Span filling follows id Software's WinQuake d_scan.c (D_DrawSpans8, D_DrawZSpans) and d_edge.c
// (D_DrawSolidSurface).
import QuakeFoundation

/// Fills the spans of one surface into the screen: textured with perspective correction every 8 pixels,
/// solid, or into the depth buffer.
enum SpanDrawing {
    /// Pixels between perspective corrections.
    static let step: Int32 = 8
    static let stepShift: Int32 = 3

    /// D_DrawSpans8: textured spans from a lit surface in the cache.
    ///
    /// The pixel loops write through the band's buffers, checked once per span rather than once per pixel:
    /// the per-pixel checks cost about a fifth of a frame at the largest modes (Docs/performance.md). A texel
    /// outside the texture still reads as 0.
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

    /// D_DrawZSpans: inverse depth for every pixel of the spans, stepped in 16.16 fixed point.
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

    /// D_DrawSolidSurface: every pixel of the spans in one colour.
    static func drawSolid(spans: [Span], first: Int?, color: UInt8, into band: ScreenBand) {
        forEachSpan(spans, from: first, in: band) { span, start in
            for offset in 0..<Int(max(span.count, 1)) { band.pixels[start + offset] = color }
        }
    }

    /// Calls `body` with each span of a surface's list that lies in the band, and where it starts. A list
    /// runs from the last row scanned to the first (each new span is put at its head), so the walk stops at
    /// the first span above the band.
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
