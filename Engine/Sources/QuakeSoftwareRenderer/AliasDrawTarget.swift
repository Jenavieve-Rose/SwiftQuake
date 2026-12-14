// SPDX-License-Identifier: GPL-2.0-or-later
// What the alias rasterizer (WinQuake's d_polyse.c: D_PolysetDrawSpans8 and the single points of
// D_PolysetDrawFinalVerts and D_PolysetRecursiveTriangle) hands on once a triangle's rows are known: the screen
// draws them at once, or BandDrawRecorder keeps them for the row bands to draw (ScreenBand.swift).

/// A type that holds a screen of palette indices and its depth buffer, one pixel at a time.
///
/// The pixel rules for alias models, sprites and particles are written once against this protocol, so
/// the same code draws into a whole ``IndexedFramebuffer`` or into the ``ScreenBand`` one task owns.
/// Both subscripts take the same offset: the pixel's row times the row width, plus its column.
///
/// ```swift
/// if depth >= Int32(pixels[depth: offset]) {
///     pixels[depth: offset] = Int16(truncatingIfNeeded: depth)
///     pixels[pixel: offset] = color
/// }
/// ```
protocol ScreenPixels {
    /// Accesses the palette index of the pixel at `offset`.
    ///
    /// - Parameter offset: The pixel's position in the screen: its row times the row width, plus its column.
    /// - Returns: The pixel's palette index.
    subscript(pixel offset: Int) -> UInt8 { get set }

    /// Accesses the inverse depth of the pixel at `offset`.
    ///
    /// A larger value is nearer, as in ``IndexedFramebuffer/depth``.
    ///
    /// - Parameter offset: The pixel's position in the screen: its row times the row width, plus its column.
    /// - Returns: The pixel's inverse depth.
    subscript(depth offset: Int) -> Int16 { get set }
}

/// A type that takes the rows and points of an alias model's triangles from the rasterizer.
///
/// ``AliasRasterizer`` works out which pixels a triangle covers and hands each row or point to its
/// target. ``IndexedFramebuffer`` draws them at once. ``BandDrawRecorder`` keeps them, so that the row
/// bands can draw them on several cores (`ScreenBand.swift`).
///
/// The rasterizer checks every row and point against ``rowWidth`` and ``pixelCount`` before it hands
/// them on, so a target doesn't check them again.
///
/// ```swift
/// var rasterizer = AliasRasterizer()
/// rasterizer.drawSpans(corners[0], corners[1], corners[2], facesFront: true, setup: setup, into: &framebuffer)
/// ```
protocol AliasDrawTarget {
    /// The number of pixels from one row of the screen to the next (`screenwidth`).
    var rowWidth: Int { get }

    /// The number of pixels on the screen.
    ///
    /// The rasterizer draws nothing at or past this offset.
    var pixelCount: Int { get }

    /// Draws or records one row of a triangle that the rasterizer has checked to lie on the screen.
    ///
    /// - Parameters:
    ///   - run: The row: where it starts, how long it is, and what it carries across.
    ///   - setup: The skin and colormap of the model the triangle belongs to.
    mutating func drawAliasSpan(_ run: AliasSpanRun, setup: AliasDrawSetup)

    /// Draws or records one point that the rasterizer has checked to lie on the screen.
    ///
    /// The point is drawn only if it passes the depth test (see
    /// ``ScreenPixels/drawTestedAliasPixel(at:depth:texel:colormapRow:setup:)``).
    ///
    /// - Parameters:
    ///   - offset: The pixel's position in the screen: its row times ``rowWidth``, plus its column.
    ///   - depth: The point's inverse depth, on the depth buffer's scale.
    ///   - texel: The offset of the point's texel in the skin.
    ///   - colormapRow: The offset of the colormap row that shades the texel: the row times 256.
    ///   - setup: The skin and colormap of the model the point belongs to.
    mutating func drawAliasPixel(at offset: Int, depth: Int32, texel: Int, colormapRow: Int, setup: AliasDrawSetup)
}

/// One row of an alias model's triangle, ready to draw (`spanpackage_t` with a pixel count).
///
/// ``AliasRasterizer`` makes one of these for each row of a triangle that has pixels on the screen and
/// hands it to an ``AliasDrawTarget``. The `var` members are the values of WinQuake's
/// `D_PolysetDrawSpans8` at the row's first pixel. The `let` members are how much each changes from
/// one pixel to the next, which is the same for every row of a triangle.
///
/// The skin position is kept in three parts, as WinQuake keeps it: ``texel`` is the offset of a whole
/// texel in the skin, and ``sFraction`` and ``tFraction`` are the 16 bits below it across and down. When
/// a fraction overflows 16 bits, ``texel`` moves on one texel or one row of the skin.
///
/// ```swift
/// let run = AliasSpanRun(
///     destination: package.destination, count: count, texel: package.texel, sFraction: package.sFraction,
///     tFraction: package.tFraction, light: package.light, depth: package.depth, depthStep: gradients.depthX,
///     lightStep: gradients.lightX, texelStep: gradients.texelStepX, sFractionStep: gradients.sFractionX,
///     tFractionStep: gradients.tFractionX)
/// run.draw(setup: setup, into: &framebuffer)
/// ```
struct AliasSpanRun: Sendable {
    /// The offset of the row's first pixel in the screen: its row times the row width, plus its column.
    var destination: Int

    /// The number of pixels in the row.
    var count: Int

    /// The offset in the skin of the texel at the first pixel.
    var texel: Int

    /// The fraction of a texel across the skin at the first pixel, in 65536ths.
    var sFraction: Int32

    /// The fraction of a texel down the skin at the first pixel, in 65536ths.
    var tFraction: Int32

    /// The light at the first pixel: a colormap row times 256, with a fraction in the low 8 bits.
    ///
    /// A lower value is brighter.
    var light: Int32

    /// The inverse depth at the first pixel, with the depth buffer's value in the high 16 bits.
    var depth: Int32

    /// The change in ``depth`` from one pixel to the next.
    let depthStep: Int32

    /// The change in ``light`` from one pixel to the next.
    let lightStep: Int32

    /// The whole texels ``texel`` moves from one pixel to the next, before the fractions carry.
    let texelStep: Int

    /// The change in ``sFraction`` from one pixel to the next.
    let sFractionStep: Int32

    /// The change in ``tFraction`` from one pixel to the next.
    let tFractionStep: Int32

    /// Draws the row's pixels that pass the depth test into `pixels`.
    ///
    /// This is the inner loop of WinQuake's `D_PolysetDrawSpans8` (`d_polyse.c`). A pixel is drawn when
    /// the high 16 bits of its inverse depth are at least the depth buffer's value, so a model draws
    /// over anything at the same depth. A drawn pixel gets its texel shaded through the colormap row
    /// its light selects, and its depth replaces the buffer's.
    ///
    /// - Parameters:
    ///   - setup: The skin and colormap of the model the row belongs to.
    ///   - pixels: The screen and depth buffer to draw into.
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
    /// Returns the palette index of a skin texel shaded through a colormap row.
    ///
    /// A texel outside the skin reads as colour 0.
    ///
    /// - Parameters:
    ///   - texel: The texel's offset in the skin.
    ///   - colormapRow: The offset of the colormap row to shade through: the row times 256.
    ///   - setup: The skin and colormap of the model being drawn.
    /// - Returns: The colour to write to the screen.
    @inline(__always)
    static func shaded(_ texel: Int, colormapRow: Int, setup: AliasDrawSetup) -> UInt8 {
        let source = texel >= 0 && texel < setup.skin.count ? Int(setup.skin[texel]) : 0
        return setup.colormap[source + colormapRow]
    }
}

extension ScreenPixels {
    /// Draws one point of an alias model if it passes the depth test.
    ///
    /// The point is drawn when `depth` is at least the depth buffer's value, as WinQuake's
    /// `D_PolysetDrawFinalVerts` and `D_PolysetRecursiveTriangle` draw theirs (`d_polyse.c`). A drawn point
    /// replaces the buffer's depth and writes its shaded texel.
    ///
    /// - Parameters:
    ///   - offset: The pixel's position in the screen: its row times the row width, plus its column.
    ///   - depth: The point's inverse depth, on the depth buffer's scale.
    ///   - texel: The offset of the point's texel in the skin.
    ///   - colormapRow: The offset of the colormap row that shades the texel: the row times 256.
    ///   - setup: The skin and colormap of the model the point belongs to.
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
    /// Accesses the palette index of the pixel at `offset`.
    ///
    /// - Parameter offset: The pixel's index in ``pixels``.
    /// - Returns: The pixel's palette index.
    subscript(pixel offset: Int) -> UInt8 {
        get { pixels[offset] }
        set { pixels[offset] = newValue }
    }

    /// Accesses the inverse depth of the pixel at `offset`.
    ///
    /// - Parameter offset: The pixel's index in ``depth``.
    /// - Returns: The pixel's inverse depth.
    subscript(depth offset: Int) -> Int16 {
        get { depth[offset] }
        set { depth[offset] = newValue }
    }

    /// The number of pixels from one row of the screen to the next, which is the screen's ``width``.
    var rowWidth: Int { width }

    /// The number of pixels on the screen.
    var pixelCount: Int { pixels.count }

    /// Draws one row of a triangle straight to the screen.
    ///
    /// - Parameters:
    ///   - run: The row: where it starts, how long it is, and what it carries across.
    ///   - setup: The skin and colormap of the model the triangle belongs to.
    mutating func drawAliasSpan(_ run: AliasSpanRun, setup: AliasDrawSetup) {
        run.draw(setup: setup, into: &self)
    }

    /// Draws one point straight to the screen if it passes the depth test.
    ///
    /// - Parameters:
    ///   - offset: The pixel's index in ``pixels`` and ``depth``.
    ///   - depth: The point's inverse depth, on the depth buffer's scale.
    ///   - texel: The offset of the point's texel in the skin.
    ///   - colormapRow: The offset of the colormap row that shades the texel: the row times 256.
    ///   - setup: The skin and colormap of the model the point belongs to.
    mutating func drawAliasPixel(at offset: Int, depth: Int32, texel: Int, colormapRow: Int, setup: AliasDrawSetup) {
        drawTestedAliasPixel(at: offset, depth: depth, texel: texel, colormapRow: colormapRow, setup: setup)
    }
}

extension ScreenBand: ScreenPixels {
    /// Accesses the palette index of the pixel at `offset` in the buffer the frame's bands share.
    ///
    /// The setter writes through the band's pointer, so it doesn't mutate the band itself.
    ///
    /// - Parameter offset: The pixel's position in the whole screen, not in the band's rows.
    /// - Returns: The pixel's palette index.
    subscript(pixel offset: Int) -> UInt8 {
        get { pixels[offset] }
        nonmutating set { pixels[offset] = newValue }
    }

    /// Accesses the inverse depth of the pixel at `offset` in the buffer the frame's bands share.
    ///
    /// The setter writes through the band's pointer, so it doesn't mutate the band itself.
    ///
    /// - Parameter offset: The pixel's position in the whole screen, not in the band's rows.
    /// - Returns: The pixel's inverse depth.
    subscript(depth offset: Int) -> Int16 {
        get { depth[offset] }
        nonmutating set { depth[offset] = newValue }
    }
}
