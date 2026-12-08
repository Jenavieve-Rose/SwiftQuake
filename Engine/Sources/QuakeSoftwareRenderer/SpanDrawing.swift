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
    static func drawTextured(
        spans: [Span], first: Int?, gradients: SpanGradients, texture: [UInt8], textureWidth: Int,
        pixels: inout [UInt8], rowWidth: Int
    ) {
        var current = first
        while let index = current {
            let span = spans[index]
            current = span.next
            var destination = rowWidth * Int(span.v) + Int(span.u)
            var walk = PerspectiveWalk(
                u: span.u, v: span.v, count: span.count, gradients: gradients, step: step, stepShift: stepShift)
            repeat {
                let run = walk.nextRun()
                var s = walk.s
                var t = walk.t
                var pixelsLeft = run.count
                repeat {
                    let texel = Int(s >> 16) + Int(t >> 16) * textureWidth
                    pixels[destination] = texture.indices.contains(texel) ? texture[texel] : 0
                    destination += 1
                    s &+= run.sStep
                    t &+= run.tStep
                    pixelsLeft -= 1
                } while pixelsLeft > 0
                walk.endRun()
            } while walk.remaining > 0
        }
    }

    /// D_DrawZSpans: inverse depth for every pixel of the spans, stepped in 16.16 fixed point.
    static func drawDepth(spans: [Span], first: Int?, gradients: SpanGradients, depth: inout [Int16], rowWidth: Int) {
        let g = gradients
        let depthStep = Int32(saturating: g.inverseDepthStepU * Float(0x8000) * Float(0x10000))
        var current = first
        while let index = current {
            let span = spans[index]
            current = span.next
            var destination = rowWidth * Int(span.v) + Int(span.u)
            let du = Float(span.u)
            let dv = Float(span.v)
            let inverseDepth = Double(g.inverseDepthOrigin + dv * g.inverseDepthStepV + du * g.inverseDepthStepU)
            var fixedDepth = Int32(saturating: inverseDepth * Double(0x8000) * Double(0x10000))
            for _ in 0..<Int(span.count) {
                depth[destination] = Int16(truncatingIfNeeded: fixedDepth >> 16)
                fixedDepth &+= depthStep
                destination += 1
            }
        }
    }

    /// D_DrawSolidSurface: every pixel of the spans in one colour.
    static func drawSolid(spans: [Span], first: Int?, color: UInt8, pixels: inout [UInt8], rowWidth: Int) {
        var current = first
        while let index = current {
            let span = spans[index]
            current = span.next
            let start = rowWidth * Int(span.v) + Int(span.u)
            for offset in 0..<Int(max(span.count, 1)) { pixels[start + offset] = color }
        }
    }
}
