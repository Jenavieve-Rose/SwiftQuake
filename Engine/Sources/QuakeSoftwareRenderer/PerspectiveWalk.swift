// SPDX-License-Identifier: GPL-2.0-or-later
// The walk along a span that id Software's WinQuake shares between d_scan.c (D_DrawSpans8, Turbulent8) and
// d_sprite.c (D_SpriteDrawSpans): texture coordinates found by a true divide every few pixels and stepped
// linearly between, clamped into the texture.
import QuakeFoundation

/// How s/z, t/z and 1/z vary across the screen, with the texture's offset and extent in 16.16.
protocol PerspectiveGradients {
    var sOverZStepU: Float { get }
    var tOverZStepU: Float { get }
    var sOverZStepV: Float { get }
    var tOverZStepV: Float { get }
    var inverseDepthStepU: Float { get }
    var inverseDepthStepV: Float { get }
    var sOverZOrigin: Float { get }
    var tOverZOrigin: Float { get }
    var inverseDepthOrigin: Float { get }
    var sAdjust: Int32 { get }
    var tAdjust: Int32 { get }
    var sExtent: Int32 { get }
    var tExtent: Int32 { get }
}

extension SpanGradients: PerspectiveGradients {}
extension SpriteGradients: PerspectiveGradients {}

/// One span cut into runs of `step` pixels. `s` and `t` are the texture position, in 16.16, where the
/// current run starts; `nextRun` finds where it ends and the per-pixel step to get there.
struct PerspectiveWalk<Gradients: PerspectiveGradients> {
    /// One run: its length and how far `s` and `t` move per pixel.
    struct Run {
        var count: Int32
        var sStep: Int32
        var tStep: Int32
    }

    let gradients: Gradients
    let step: Int32
    let stepShift: Int32
    /// 1/z at the start of the span, before any run.
    let startInverseDepth: Float
    var s: Int32
    var t: Int32
    /// Pixels not yet in a run.
    private(set) var remaining: Int32
    private var sOverZ: Float
    private var tOverZ: Float
    private var inverseDepth: Float
    private var sNext: Int32 = 0
    private var tNext: Int32 = 0

    @inline(__always)
    init(u: Int32, v: Int32, count: Int32, gradients g: Gradients, step: Int32, stepShift: Int32) {
        gradients = g
        self.step = step
        self.stepShift = stepShift
        remaining = count
        let du = Float(u)
        let dv = Float(v)
        sOverZ = g.sOverZOrigin + dv * g.sOverZStepV + du * g.sOverZStepU
        tOverZ = g.tOverZOrigin + dv * g.tOverZStepV + du * g.tOverZStepU
        inverseDepth = g.inverseDepthOrigin + dv * g.inverseDepthStepV + du * g.inverseDepthStepU
        startInverseDepth = inverseDepth
        let z = Float(0x10000) / inverseDepth
        s = (Int32(saturating: sOverZ * z) &+ g.sAdjust).clampedHighFirst(low: 0, high: g.sExtent)
        t = (Int32(saturating: tOverZ * z) &+ g.tAdjust).clampedHighFirst(low: 0, high: g.tExtent)
    }

    /// Takes the next run: a whole step, or what is left, whose last pixel is found exactly.
    @inline(__always)
    mutating func nextRun() -> Run {
        let g = gradients
        let count = remaining >= step ? step : remaining
        remaining -= count
        if remaining != 0 {
            sOverZ += g.sOverZStepU * Float(step)
            tOverZ += g.tOverZStepU * Float(step)
            inverseDepth += g.inverseDepthStepU * Float(step)
        } else {
            let last = Float(count - 1)
            sOverZ += g.sOverZStepU * last
            tOverZ += g.tOverZStepU * last
            inverseDepth += g.inverseDepthStepU * last
        }
        let z = Float(0x10000) / inverseDepth
        sNext = (Int32(saturating: sOverZ * z) &+ g.sAdjust).clampedHighFirst(low: step, high: g.sExtent)
        tNext = (Int32(saturating: tOverZ * z) &+ g.tAdjust).clampedHighFirst(low: step, high: g.tExtent)
        if remaining != 0 {
            return Run(count: count, sStep: (sNext &- s) >> stepShift, tStep: (tNext &- t) >> stepShift)
        }
        // A one-pixel run never steps, so its step does not matter.
        guard count > 1 else { return Run(count: count, sStep: 0, tStep: 0) }
        return Run(count: count, sStep: (sNext &- s) / (count - 1), tStep: (tNext &- t) / (count - 1))
    }

    /// Moves to the end of the run just drawn.
    @inline(__always)
    mutating func endRun() {
        s = sNext
        t = tNext
    }
}
