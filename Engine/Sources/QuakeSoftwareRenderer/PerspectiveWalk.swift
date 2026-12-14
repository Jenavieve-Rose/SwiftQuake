// SPDX-License-Identifier: GPL-2.0-or-later
// The walk along a span that id Software's WinQuake shares between d_scan.c (D_DrawSpans8, Turbulent8) and
// d_sprite.c (D_SpriteDrawSpans): texture coordinates found by a true divide every few pixels and stepped
// linearly between, clamped into the texture.
import QuakeFoundation

/// A type that describes how s/z, t/z and 1/z vary across the screen, with the texture's offset and extent in
/// 16.16.
///
/// A perspective-correct texture lookup divides the texture coordinates by depth. Both `s/z` and `1/z` are
/// linear in screen space, so each is described by an origin and a step for each screen axis (`U` is across,
/// `V` is down). ``PerspectiveWalk`` evaluates them at a span's start and steps them along it. ``SpanGradients``
/// (surfaces and turbulent water) and ``SpriteGradients`` (sprites) conform.
protocol PerspectiveGradients {
    /// How much s/z changes for one pixel across the screen.
    var sOverZStepU: Float { get }

    /// How much t/z changes for one pixel across the screen.
    var tOverZStepU: Float { get }

    /// How much s/z changes for one pixel down the screen.
    var sOverZStepV: Float { get }

    /// How much t/z changes for one pixel down the screen.
    var tOverZStepV: Float { get }

    /// How much 1/z changes for one pixel across the screen.
    var inverseDepthStepU: Float { get }

    /// How much 1/z changes for one pixel down the screen.
    var inverseDepthStepV: Float { get }

    /// The value of s/z at screen position (0, 0).
    var sOverZOrigin: Float { get }

    /// The value of t/z at screen position (0, 0).
    var tOverZOrigin: Float { get }

    /// The value of 1/z at screen position (0, 0).
    var inverseDepthOrigin: Float { get }

    /// The 16.16 offset added to `s` to move it to the corner of the texels being read.
    var sAdjust: Int32 { get }

    /// The 16.16 offset added to `t` to move it to the corner of the texels being read.
    var tAdjust: Int32 { get }

    /// The largest 16.16 value `s` may take, so that the texel read stays inside the texels being read.
    var sExtent: Int32 { get }

    /// The largest 16.16 value `t` may take, so that the texel read stays inside the texels being read.
    var tExtent: Int32 { get }
}

extension SpanGradients: PerspectiveGradients {}
extension SpriteGradients: PerspectiveGradients {}

/// One span cut into runs of `step` pixels, with a perspective divide at the end of each run.
///
/// `s` and `t` are the texture position, in 16.16, where the current run starts; ``nextRun()`` finds where
/// it ends and the per-pixel step to get there. A caller draws the run by stepping `s` and `t` by the run's
/// steps, then calls ``endRun()`` to move to the next run, and repeats while ``remaining`` is above zero. The
/// last run is shorter when the span isn't a whole number of steps, and its end is found exactly.
///
/// The walk is shared by the surface spans, the turbulent spans and the sprite spans, which differ only in
/// their gradients and step (8 or 16 pixels).
///
/// ```swift
/// var walk = PerspectiveWalk(
///     u: span.u, v: span.v, count: span.count, gradients: gradients, step: step, stepShift: stepShift)
/// repeat {
///     let run = walk.nextRun()
///     var s = walk.s
///     var t = walk.t
///     for _ in 0..<run.count {
///         // Read the texel at (s >> 16, t >> 16), then:
///         s &+= run.sStep
///         t &+= run.tStep
///     }
///     walk.endRun()
/// } while walk.remaining > 0
/// ```
struct PerspectiveWalk<Gradients: PerspectiveGradients> {
    /// One run of pixels drawn with a constant texture step.
    ///
    /// ``PerspectiveWalk/nextRun()`` makes one for each stretch of a span. The caller starts at the walk's `s`
    /// and `t`, and adds `sStep` and `tStep` after each of the `count` pixels.
    ///
    /// ```swift
    /// let run = walk.nextRun()
    /// var s = walk.s
    /// for _ in 0..<run.count { s &+= run.sStep }
    /// ```
    struct Run {
        /// The number of pixels in the run, at most the walk's ``step``.
        var count: Int32

        /// How far `s` moves for each pixel of the run, in 16.16.
        var sStep: Int32

        /// How far `t` moves for each pixel of the run, in 16.16.
        var tStep: Int32
    }

    /// The gradients the walk evaluates.
    let gradients: Gradients

    /// The length of a run, in pixels.
    let step: Int32

    /// The base-2 logarithm of ``step``, so that a division by the step is a shift.
    let stepShift: Int32

    /// 1/z at the start of the span, before any run.
    let startInverseDepth: Float

    /// The horizontal texture position at the start of the current run, in 16.16.
    var s: Int32

    /// The vertical texture position at the start of the current run, in 16.16.
    var t: Int32

    /// Pixels not yet in a run.
    private(set) var remaining: Int32

    /// The current value of s/z, stepped along the span.
    private var sOverZ: Float

    /// The current value of t/z, stepped along the span.
    private var tOverZ: Float

    /// The current value of 1/z, stepped along the span.
    private var inverseDepth: Float

    /// The horizontal texture position at the end of the current run, in 16.16.
    private var sNext: Int32 = 0

    /// The vertical texture position at the end of the current run, in 16.16.
    private var tNext: Int32 = 0

    /// Creates a walk positioned at the start of a span.
    ///
    /// The texture position at the start is found by a true divide and clamped to the texture, as the first
    /// pixel of a WinQuake span is.
    ///
    /// - Parameters:
    ///   - u: The screen column of the span's first pixel.
    ///   - v: The screen row of the span.
    ///   - count: The number of pixels in the span.
    ///   - g: The gradients to evaluate.
    ///   - step: The length of a run, in pixels.
    ///   - stepShift: The base-2 logarithm of `step`.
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
    ///
    /// The run starts at ``s`` and ``t``, which this call leaves alone. It ends at a position found by a
    /// perspective divide and clamped between `step` and the gradients' extent, as WinQuake's spans do. A
    /// run that isn't the last has its step shifted down by ``stepShift``; the last run divides by its
    /// length less one, because its final pixel is the exact end.
    ///
    /// - Precondition: ``remaining`` is above zero.
    /// - Returns: The run's length and its per-pixel steps in `s` and `t`.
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
    ///
    /// Sets ``s`` and ``t`` to where ``nextRun()`` found the run to end, so the next run starts there.
    @inline(__always)
    mutating func endRun() {
        s = sNext
        t = tNext
    }
}
