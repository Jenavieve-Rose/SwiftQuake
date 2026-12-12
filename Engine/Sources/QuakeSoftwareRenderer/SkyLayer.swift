// SPDX-License-Identifier: GPL-2.0-or-later
// The scrolling sky follows id Software's WinQuake r_sky.c (R_InitSky, R_MakeSky, R_SetSkyFrame) and
// d_sky.c (D_Sky_uv_To_st, D_DrawSkyScans8).
import QuakeAssets
import QuakeFoundation

/// Two cloud layers combined into one 128 by 128 tile (`newsky`), and the screen spans that show it.
package struct SkyLayer: Sendable {
    package init() {}

    package static let size = 128
    package static let mask = size - 1
    /// Rows of the lower layer are 131 bytes so four-byte reads near the end stay inside it.
    package static let lowerRowLength = 131
    /// The layer scrolls 8 texels a second (`iskyspeed`).
    package static let speed: Float = 8
    /// Pixels between perspective corrections (`SKY_SPAN_MAX`).
    package static let spanStep: Int32 = 32
    package static let spanShift: Int32 = 5
    /// The sky times repeat every 512 seconds: 128 texels × 8 / gcd(8, 2) × 2 / gcd(8, 2).
    package static let period: Float = 512

    /// Columns 128 to 255 of each row: the upper layer, fixed; columns 0 to 127 are made each frame.
    package var tile = [UInt8](repeating: 0, count: size * size * 2)
    package var lower = [UInt8](repeating: 0, count: size * lowerRowLength)
    package var lowerMask = [UInt8](repeating: 0, count: size * lowerRowLength)
    /// Sky time this frame, in seconds within the period (`skytime`).
    package var time: Float = 0
    /// Whether this frame's tile is built (`r_skymade`).
    package var isMade = false

    /// R_InitSky: splits a 256 by 128 sky texture into its two layers; index 0 in the lower one is clear.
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

    /// R_SetSkyFrame: the sky time for a client time.
    package mutating func setFrame(clientTime: Double) {
        let wraps = Float(Int32(saturating: clientTime / Double(Self.period))) * Self.period
        time = Float(clientTime - Double(wraps))
        isMade = false
    }

    /// R_MakeSky: the lower layer, scrolled, laid over the upper one.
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

    /// R_MakeSky's tile alone, 128 bytes a row, without changing the layer.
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

    /// D_Sky_uv_To_st: the tile coordinates in 16.16 under a screen pixel.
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

    /// D_DrawSkyScans8.
    func drawSpans(
        spans: [Span], first: Int?, view: ViewOrientation, projection: ViewProjection, into band: ScreenBand
    ) {
        SpanDrawing.forEachSpan(spans, from: first, in: band) { span, start in
            drawSpan(span, start: start, view: view, projection: projection, pixels: band.pixels)
        }
    }

    // One span in runs of 32 pixels, each run's end found by a perspective divide.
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
