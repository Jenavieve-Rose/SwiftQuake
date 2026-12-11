// SPDX-License-Identifier: GPL-2.0-or-later
// What the alias rasterizer (WinQuake's d_polyse.c: D_PolysetDrawSpans8 and the single points of
// D_PolysetDrawFinalVerts and D_PolysetRecursiveTriangle) hands on once a triangle's rows are known: the screen
// draws them at once, or BandDrawRecorder keeps them for the row bands to draw (ScreenBand.swift).

/// A screen and depth buffer the model, sprite and particle pixel rules read and write.
protocol ScreenPixels {
    subscript(pixel offset: Int) -> UInt8 { get set }
    subscript(depth offset: Int) -> Int16 { get set }
}

/// Where the alias rasterizer sends a triangle's rows and points.
protocol AliasDrawTarget {
    /// Bytes from one row of the screen to the next (`screenwidth`).
    var rowWidth: Int { get }
    /// Pixels on the screen; nothing is drawn at or past this offset.
    var pixelCount: Int { get }
    /// One row of a triangle, already checked to lie on the screen.
    mutating func drawAliasSpan(_ run: AliasSpanRun, setup: AliasDrawSetup)
    /// One point, already checked to lie on the screen, drawn if it passes the depth test.
    mutating func drawAliasPixel(at offset: Int, depth: Int32, texel: Int, colormapRow: Int, setup: AliasDrawSetup)
}

/// One row of a triangle (`spanpackage_t`) with D_PolysetDrawSpans8's interpolants at its first pixel and the
/// triangle's steps across.
struct AliasSpanRun: Sendable {
    var destination: Int
    var count: Int
    var texel: Int
    var sFraction: Int32
    var tFraction: Int32
    var light: Int32
    var depth: Int32
    let depthStep: Int32
    let lightStep: Int32
    let texelStep: Int
    let sFractionStep: Int32
    let tFractionStep: Int32

    /// D_PolysetDrawSpans8's inner loop: each pixel depth tested against the high half of 1/z, the texel
    /// shaded through the light's colormap row.
    @inline(__always)
    func draw<Pixels: ScreenPixels>(setup: AliasDrawSetup, into pixels: inout Pixels) {
        var texel = texel
        var sFraction = sFraction
        var tFraction = tFraction
        var light = light
        var depth = depth
        for destination in destination..<(destination + count) {
            if (depth >> 16) >= Int32(pixels[depth: destination]) {
                pixels[pixel: destination] = AliasRasterizer.shaded(
                    texel, colormapRow: Int(light & 0xFF00), setup: setup)
                pixels[depth: destination] = Int16(truncatingIfNeeded: depth >> 16)
            }
            depth &+= depthStep
            light &+= lightStep
            texel += texelStep
            sFraction &+= sFractionStep
            texel += Int(sFraction >> 16)
            sFraction &= 0xFFFF
            tFraction &+= tFractionStep
            if tFraction & 0x10000 != 0 {
                texel += Int(setup.skinWidth)
                tFraction &= 0xFFFF
            }
        }
    }
}

extension AliasRasterizer {
    /// A skin texel through a colormap row; a texel off the skin reads colour 0.
    @inline(__always)
    static func shaded(_ texel: Int, colormapRow: Int, setup: AliasDrawSetup) -> UInt8 {
        let source = texel >= 0 && texel < setup.skin.count ? Int(setup.skin[texel]) : 0
        return setup.colormap[source + colormapRow]
    }
}

extension ScreenPixels {
    /// One point: the depth test against the high half of 1/z, then the shaded texel.
    @inline(__always)
    mutating func drawTestedAliasPixel(
        at offset: Int, depth: Int32, texel: Int, colormapRow: Int, setup: AliasDrawSetup
    ) {
        guard depth >= Int32(self[depth: offset]) else { return }
        self[depth: offset] = Int16(truncatingIfNeeded: depth)
        self[pixel: offset] = AliasRasterizer.shaded(texel, colormapRow: colormapRow, setup: setup)
    }
}

extension IndexedFramebuffer: ScreenPixels, AliasDrawTarget {
    subscript(pixel offset: Int) -> UInt8 {
        get { pixels[offset] }
        set { pixels[offset] = newValue }
    }

    subscript(depth offset: Int) -> Int16 {
        get { depth[offset] }
        set { depth[offset] = newValue }
    }

    var rowWidth: Int { width }
    var pixelCount: Int { pixels.count }

    mutating func drawAliasSpan(_ run: AliasSpanRun, setup: AliasDrawSetup) {
        run.draw(setup: setup, into: &self)
    }

    mutating func drawAliasPixel(at offset: Int, depth: Int32, texel: Int, colormapRow: Int, setup: AliasDrawSetup) {
        drawTestedAliasPixel(at: offset, depth: depth, texel: texel, colormapRow: colormapRow, setup: setup)
    }
}

extension ScreenBand: ScreenPixels {
    subscript(pixel offset: Int) -> UInt8 {
        get { pixels[offset] }
        nonmutating set { pixels[offset] = newValue }
    }

    subscript(depth offset: Int) -> Int16 {
        get { depth[offset] }
        nonmutating set { depth[offset] = newValue }
    }
}
