// SPDX-License-Identifier: GPL-2.0-or-later
// The scrolling sky follows id Software's WinQuake r_sky.c (R_InitSky, R_MakeSky, R_SetSkyFrame) and
// d_sky.c (D_Sky_uv_To_st, D_DrawSkyScans8).
import QuakeAssets
import QuakeFoundation

/// Two cloud layers combined into one 128 by 128 tile (`newsky`), and the screen spans that show it.
///
/// A level's sky texture is 256 by 128: the right half is the upper layer of clouds and the left half the
/// lower layer, whose palette index 0 is see-through. ``load(_:)`` splits the texture when a level loads.
/// Each frame ``setFrame(clientTime:)`` sets the sky time, and ``make()`` scrolls the lower layer over the
/// upper one into ``tile`` the first time a sky span needs it. ``drawSpans(spans:first:view:projection:into:)``
/// then fills the sky's screen spans from the tile, finding each pixel by projecting it onto a flattened
/// dome (``textureCoordinates(u:v:view:projection:)``). The Metal renderer keeps its own layer and reads
/// ``composedTile()`` and ``time`` to do the same on the GPU.
///
/// ```swift
/// var sky = SkyLayer()
/// for texture in brush.tables.textures where texture.isSky { sky.load(texture) }
/// sky.setFrame(clientTime: time)
/// if !sky.isMade { sky.make() }
/// ```
package struct SkyLayer: Sendable {
    /// Creates a layer with an empty tile, which shows no sky until ``load(_:)`` is called.
    package init() {}

    /// The width and height of the combined tile, in texels.
    package static let size = 128

    /// The mask that wraps a texel coordinate into the tile.
    package static let mask = size - 1

    /// Rows of the lower layer are 131 bytes so four-byte reads near the end stay inside it.
    package static let lowerRowLength = 131

    /// The layer scrolls 8 texels a second (`iskyspeed`).
    package static let speed: Float = 8

    /// Pixels between perspective corrections (`SKY_SPAN_MAX`).
    package static let spanStep: Int32 = 32

    /// The base-2 logarithm of ``spanStep``, to divide a coordinate difference by it with a shift.
    package static let spanShift: Int32 = 5

    /// The sky times repeat every 512 seconds: 128 texels × 8 / gcd(8, 2) × 2 / gcd(8, 2).
    package static let period: Float = 512

    /// The upper layer and the combined result, as 256 texels a row for 128 rows.
    ///
    /// Columns 128 to 255 of each row are the upper layer, fixed; columns 0 to 127 are made each frame.
    package var tile = [UInt8](repeating: 0, count: size * size * 2)

    /// The lower layer, 128 rows of ``lowerRowLength`` bytes, the first 128 columns repeated at the end.
    package var lower = [UInt8](repeating: 0, count: size * lowerRowLength)

    /// A mask for ``lower``: 0 where the layer has a colour and 0xFF where its index is 0 and the upper
    /// layer shows through.
    package var lowerMask = [UInt8](repeating: 0, count: size * lowerRowLength)

    /// Sky time this frame, in seconds within the period (`skytime`).
    package var time: Float = 0

    /// A Boolean value that indicates whether this frame's tile is built (`r_skymade`).
    package var isMade = false

    /// Splits a 256 by 128 sky texture into its two layers, as R_InitSky does.
    ///
    /// Palette index 0 in the lower layer is clear. A texture with fewer than 256 by 128 texels in its
    /// first mip level leaves the layer unchanged.
    ///
    /// - Parameter texture: The level's sky texture.
    package mutating func load(_ texture: BrushTexture) {
        let source = texture.mipLevels.first ?? []
        let rowLength = Self.size * 2
        guard source.count >= rowLength * Self.size else { return }
        for row in 0..<Self.size {
            for column in 0..<Self.size {
                tile[row * rowLength + column + Self.size] = source[row * rowLength + column + Self.size]
            }
            for column in 0..<Self.lowerRowLength {
                let texel = source[row * rowLength + (column & 0x7F)]
                lower[row * Self.lowerRowLength + column] = texel
                lowerMask[row * Self.lowerRowLength + column] = texel != 0 ? 0 : 0xff
            }
        }
    }

    /// Sets the sky time for a client time, as R_SetSkyFrame does, and marks the tile as not yet made.
    ///
    /// - Parameter clientTime: The client's time, in seconds. The sky time is this value wrapped to
    ///   ``period``.
    package mutating func setFrame(clientTime: Double) {
        let wraps = Float(Int32(saturating: clientTime / Double(Self.period))) * Self.period
        time = Float(clientTime - Double(wraps))
        isMade = false
    }

    /// Lays the lower layer, scrolled by the sky time, over the upper one, as R_MakeSky does.
    ///
    /// The result goes in columns 0 to 127 of ``tile``, and ``isMade`` becomes `true`.
    package mutating func make() {
        isMade = true
        let shift = Int(Int32(saturating: time * Self.speed))
        let rowLength = Self.size * 2
        for row in 0..<Self.size {
            let base = ((row + shift) & Self.mask) * Self.lowerRowLength
            for column in 0..<Self.size {
                let offset = base + ((column + shift) & Self.mask)
                tile[row * rowLength + column] =
                    (tile[row * rowLength + column + Self.size] & lowerMask[offset]) | lower[offset]
            }
        }
    }

    /// Returns the tile R_MakeSky would build for the current sky time, without changing the layer.
    ///
    /// - Returns: The combined tile, 128 rows of 128 palette indices, row by row.
    package func composedTile() -> [UInt8] {
        let shift = Int(Int32(saturating: time * Self.speed))
        let rowLength = Self.size * 2
        return [UInt8](unsafeUninitializedCapacity: Self.size * Self.size) { result, count in
            tile.withUnsafeBufferPointer { tile in
                lower.withUnsafeBufferPointer { lower in
                    lowerMask.withUnsafeBufferPointer { lowerMask in
                        for row in 0..<Self.size {
                            let base = ((row + shift) & Self.mask) * Self.lowerRowLength
                            let upper = row * rowLength + Self.size
                            for column in 0..<Self.size {
                                let offset = base + ((column + shift) & Self.mask)
                                result[row * Self.size + column] =
                                    (tile[upper + column] & lowerMask[offset]) | lower[offset]
                            }
                        }
                    }
                }
            }
            count = Self.size * Self.size
        }
    }

    /// Returns the tile coordinates under a screen pixel, as D_Sky_uv_To_st does.
    ///
    /// The pixel's view ray is flattened (its vertical part is multiplied by 3), normalised, and scaled
    /// onto the tile, then offset by the scroll. Both results are in 16.16 fixed point, so the integer
    /// texel is `value >> 16`, wrapped by ``mask``.
    ///
    /// - Parameters:
    ///   - u: The pixel's column, in screen pixels.
    ///   - v: The pixel's row, in screen pixels.
    ///   - view: The camera's forward, right and up directions.
    ///   - projection: The view's rectangle and the screen's size.
    /// - Returns: The tile's horizontal and vertical coordinates, in that order.
    package func textureCoordinates(u: Int32, v: Int32, view: ViewOrientation, projection: ViewProjection) -> (
        Int32, Int32
    ) {
        let rect = projection.rect
        let span = Float(rect.width >= rect.height ? rect.width : rect.height)
        let halfWidth = Int32(projection.screen.width >> 1)
        let halfHeight = Int32(projection.screen.height >> 1)
        let wu = Float(8192.0 * Double(Float(u - halfWidth)) / Double(span))
        let wv = Float(8192.0 * Double(Float(halfHeight - v)) / Double(span))
        var end = SIMD3<Float>(
            Float(4096) * view.forward.x + wu * view.right.x + wv * view.up.x,
            Float(4096) * view.forward.y + wu * view.right.y + wv * view.up.y,
            Float(4096) * view.forward.z + wu * view.right.z + wv * view.up.z)
        end.z *= 3
        end = CMath.normalized(end)
        let scroll = time * Self.speed
        let reach = Float(6 * (Self.size / 2 - 1))
        return (
            Int32(saturating: (scroll + reach * end.x) * Float(0x10000)),
            Int32(saturating: (scroll + reach * end.y) * Float(0x10000))
        )
    }

    /// Draws the sky's spans into a band of the screen, as D_DrawSkyScans8 does.
    ///
    /// The tile must have been made for this frame (see ``make()``).
    ///
    /// - Parameters:
    ///   - spans: The frame's spans, from which the chain starting at `first` is drawn.
    ///   - first: The index of the first span of the sky's chain, or `nil` when there are none.
    ///   - view: The camera's forward, right and up directions.
    ///   - projection: The view's rectangle and the screen's size.
    ///   - band: The horizontal band of the screen to draw into.
    func drawSpans(
        spans: [Span], first: Int?, view: ViewOrientation, projection: ViewProjection, into band: ScreenBand
    ) {
        SpanDrawing.forEachSpan(spans, from: first, in: band) { span, start in
            drawSpan(span, start: start, view: view, projection: projection, pixels: band.pixels)
        }
    }

    /// Draws one span in runs of ``spanStep`` pixels, each run's end found by a perspective divide.
    ///
    /// The tile coordinates are exact at the ends of each run and stepped linearly between them.
    ///
    /// - Parameters:
    ///   - span: The span to draw: its start column, row and pixel count.
    ///   - start: The index in `pixels` of the span's first pixel.
    ///   - view: The camera's forward, right and up directions.
    ///   - projection: The view's rectangle and the screen's size.
    ///   - pixels: The band's pixels, as palette indices.
    private func drawSpan(
        _ span: Span, start: Int, view: ViewOrientation, projection: ViewProjection,
        pixels: UnsafeMutableBufferPointer<UInt8>
    ) {
        let coordinateMask: Int32 = 0x007F_0000
        var destination = start
        var count = span.count
        var u = span.u
        var (s, t) = textureCoordinates(u: u, v: span.v, view: view, projection: projection)
        var sStep: Int32 = 0
        var tStep: Int32 = 0
        var sNext: Int32 = 0
        var tNext: Int32 = 0
        repeat {
            let runCount = count >= Self.spanStep ? Self.spanStep : count
            count -= runCount
            if count != 0 {
                u += runCount
                (sNext, tNext) = textureCoordinates(u: u, v: span.v, view: view, projection: projection)
                sStep = (sNext &- s) >> Self.spanShift
                tStep = (tNext &- t) >> Self.spanShift
            } else if runCount - 1 > 0 {
                u += runCount - 1
                (sNext, tNext) = textureCoordinates(u: u, v: span.v, view: view, projection: projection)
                sStep = (sNext &- s) / (runCount - 1)
                tStep = (tNext &- t) / (runCount - 1)
            }
            var remainingPixels = runCount
            repeat {
                pixels[destination] = tile[Int(((t & coordinateMask) >> 8) + ((s & coordinateMask) >> 16))]
                destination += 1
                s &+= sStep
                t &+= tStep
                remainingPixels -= 1
            } while remainingPixels > 0
            s = sNext
            t = tNext
        } while count > 0
    }
}
