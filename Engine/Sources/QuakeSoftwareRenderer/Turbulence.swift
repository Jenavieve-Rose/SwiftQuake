// SPDX-License-Identifier: GPL-2.0-or-later
// Liquid surfaces and the underwater view follow id Software's WinQuake r_main.c (R_InitTurb) and d_scan.c
// (Turbulent8, D_DrawTurbulent8Span, D_WarpScreen); the constants are r_local.h's AMP, AMP2 and SPEED.
import Foundation
import QuakeFoundation

/// The sine tables liquids and the underwater warp ripple by (`sintable`, `intsintable`).
package struct TurbulenceTables: Sendable {
    /// Entries in one ripple cycle (`CYCLE`).
    package static let cycle = 128
    /// The ripple advances this many entries a second (`SPEED`).
    package static let speed = 20.0
    /// Ripple amplitude on liquids in 16.16 texels (`AMP`), and on the warped screen in pixels (`AMP2`).
    package static let surfaceAmplitude = 8 * 0x10000
    package static let screenAmplitude = 3
    /// The largest screen dimension the tables cover (`MAXDIMENSION`).
    package static let maximumDimension = ScreenGeometry.maximumWidth

    package let surface: [Int32]
    package let screen: [Int]

    package init() {
        let count = Self.maximumDimension + Self.cycle
        let angles = (0..<count).map { sin(Double($0) * 3.14159 * 2 / Double(Self.cycle)) }
        surface = angles.map {
            Int32(saturating: Double(Self.surfaceAmplitude) + $0 * Double(Self.surfaceAmplitude))
        }
        screen = angles.map { Int(Int32(saturating: Double(Self.screenAmplitude) + $0 * Double(Self.screenAmplitude))) }
    }

    /// Where in the tables the ripple starts at `time`.
    package static func phase(time: Double) -> Int { Int(Int32(saturating: time * speed)) & (cycle - 1) }
}

/// Turbulent8: liquid spans, the texture rippled by the sine table, corrected every 16 pixels.
package enum TurbulentSpans {
    package static let step: Int32 = 16
    package static let stepShift: Int32 = 4
    /// A liquid texture is read as 64 by 64 texels.
    package static let textureSize: Int32 = 64

    static func draw(
        spans: [Span], first: Int?, gradients: SpanGradients, texture: [UInt8], tables: TurbulenceTables,
        time: Double, into band: ScreenBand
    ) {
        let phase = TurbulenceTables.phase(time: time)
        let coordinateMask = (Int32(TurbulenceTables.cycle) << 16) - 1
        SpanDrawing.forEachSpan(spans, from: first, in: band) { span, start in
            var destination = start
            var walk = PerspectiveWalk(
                u: span.u, v: span.v, count: span.count, gradients: gradients, step: step, stepShift: stepShift)
            repeat {
                let run = walk.nextRun()
                var s = walk.s & coordinateMask
                var t = walk.t & coordinateMask
                var pixelsLeft = run.count
                repeat {
                    let texel = rippledTexel(s: s, t: t, phase: phase, tables: tables)
                    band.pixels[destination] = texture.indices.contains(texel) ? texture[texel] : 0
                    destination += 1
                    s &+= run.sStep
                    t &+= run.tStep
                    pixelsLeft -= 1
                } while pixelsLeft > 0
                walk.endRun()
            } while walk.remaining > 0
        }
    }

    // Each coordinate is pushed along by the sine of the other, then wrapped into the 64 by 64 texture.
    @inline(__always)
    private static func rippledTexel(s: Int32, t: Int32, phase: Int, tables: TurbulenceTables) -> Int {
        let cycleMask = Int32(TurbulenceTables.cycle - 1)
        let sTurbulence = ((s &+ tables.surface[phase + Int((t >> 16) & cycleMask)]) >> 16) & 63
        let tTurbulence = ((t &+ tables.surface[phase + Int((s >> 16) & cycleMask)]) >> 16) & 63
        return Int((tTurbulence << 6) + sTurbulence)
    }
}

extension SoftwareRenderer {
    /// D_WarpScreen: the underwater view, each row and column displaced by the screen sine table.
    package func warpScreen() {
        let rect = projection.rect
        let amplitude = TurbulenceTables.screenAmplitude
        let width = rect.width
        let height = rect.height
        let widthRatio = Float(width) / Float(rect.width)
        let heightRatio = Float(height) / Float(rect.height)
        let rowWidth = framebuffer.width
        var rows = [Int](repeating: 0, count: height + amplitude * 2)
        for v in rows.indices {
            let row = Int32(saturating: Float(v) * heightRatio * Float(height) / Float(height + amplitude * 2))
            rows[v] = rect.y * rowWidth + rowWidth * Int(row)
        }
        var columns = [Int](repeating: 0, count: width + amplitude * 2)
        for u in columns.indices {
            columns[u] =
                rect.x + Int(Int32(saturating: Float(u) * widthRatio * Float(width) / Float(width + amplitude * 2)))
        }
        let phase = TurbulenceTables.phase(time: time)
        let ripple = turbulence.screen
        warpSource.replaceSubrange(warpSource.indices, with: framebuffer.pixels)
        // Each band writes only its own rows and reads the copy, so the bands cannot disturb one another.
        let source = warpSource
        let rowStarts = rows
        let columnStarts = columns
        let bands = IndexedFramebuffer.bands(for: rect.y..<(rect.y + height))
        framebuffer.withBands(bands) { _, band in
            for row in band.rows {
                let v = Int(row) - rect.y
                let destination = Int(row) * rowWidth + rect.x
                let columnBase = ripple[phase + v]
                for u in 0..<width {
                    band.pixels[destination + u] =
                        source[rowStarts[v + ripple[phase + u]] + columnStarts[columnBase + u]]
                }
            }
        }
    }
}
