// SPDX-License-Identifier: GPL-2.0-or-later
// The span loop follows id Software's WinQuake d_sprite.c (D_SpriteDrawSpans, the portable C version).
import QuakeAssets
import QuakeFoundation

/// One sprite as its spans are drawn: the image and the gradients.
struct SpriteDraw: Sendable {
    let image: IndexedImage
    let gradients: SpriteGradients

    /// One of the sprite's spans, starting at `start`.
    @inline(__always)
    func draw<Pixels: ScreenPixels>(_ span: SpriteSpan, start: Int, into pixels: inout Pixels) {
        SpriteRasterizer.drawSpan(span, start: start, image: image, gradients: gradients, into: &pixels)
    }
}

/// Where a sprite's spans go: the screen at once, or BandDrawRecorder for the row bands.
protocol SpriteDrawTarget {
    var rowWidth: Int { get }
    var pixelCount: Int { get }
    /// The sprite the spans that follow belong to.
    mutating func beginSprite(_ sprite: SpriteDraw)
    /// One span, already checked to lie on the screen.
    mutating func drawSpriteSpan(_ span: SpriteSpan, start: Int, sprite: SpriteDraw)
}

extension IndexedFramebuffer: SpriteDrawTarget {
    mutating func beginSprite(_ sprite: SpriteDraw) {}

    mutating func drawSpriteSpan(_ span: SpriteSpan, start: Int, sprite: SpriteDraw) {
        sprite.draw(span, start: start, into: &self)
    }
}

extension SpriteRasterizer {
    /// `TRANSPARENT_COLOR`.
    static let transparentIndex: UInt8 = 255
    /// Pixels between perspective corrections.
    static let step: Int32 = 8
    static let stepShift: Int32 = 3

    /// D_SpriteDrawSpans: texture coordinates exact every 8 pixels and stepped linearly between.
    func drawSpans<Target: SpriteDrawTarget>(image: IndexedImage, gradients: SpriteGradients, into target: inout Target)
    {
        let sprite = SpriteDraw(image: image, gradients: gradients)
        target.beginSprite(sprite)
        var index = 0
        repeat {
            let span = spans[index]
            index += 1
            let start = Int(span.v) * target.rowWidth + Int(span.u)
            guard span.count > 0, span.v >= 0, span.u >= 0, start + Int(span.count) <= target.pixelCount
            else { continue }
            target.drawSpriteSpan(span, start: start, sprite: sprite)
        } while index < spans.count && spans[index].count != Self.listEnd
    }

    /// One span in runs of up to 8 pixels, each run's end found by a perspective divide.
    static func drawSpan<Pixels: ScreenPixels>(
        _ span: SpriteSpan, start: Int, image: IndexedImage, gradients: SpriteGradients, into framebuffer: inout Pixels
    ) {
        let depthStep = Int32(saturating: gradients.inverseDepthStepU * 32768 * 65536)
        var walk = PerspectiveWalk(
            u: span.u, v: span.v, count: span.count, gradients: gradients, step: Self.step,
            stepShift: Self.stepShift)
        var depth = Int32(saturating: walk.startInverseDepth * 32768 * 65536)
        var destination = start
        repeat {
            let run = walk.nextRun()
            var s = walk.s
            var t = walk.t
            for _ in 0..<run.count {
                let texel = Int(s >> 16) + Int(t >> 16) * image.width
                let color = image.pixels.indices.contains(texel) ? image.pixels[texel] : Self.transparentIndex
                if color != Self.transparentIndex && Int32(framebuffer[depth: destination]) <= depth >> 16 {
                    framebuffer[depth: destination] = Int16(truncatingIfNeeded: depth >> 16)
                    framebuffer[pixel: destination] = color
                }
                depth &+= depthStep
                destination += 1
                s &+= run.sStep
                t &+= run.tStep
            }
            walk.endRun()
        } while walk.remaining > 0
    }
}
