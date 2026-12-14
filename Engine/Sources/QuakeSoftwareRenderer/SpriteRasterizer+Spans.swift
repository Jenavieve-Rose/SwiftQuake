// SPDX-License-Identifier: GPL-2.0-or-later
// The span loop follows id Software's WinQuake d_sprite.c (D_SpriteDrawSpans, the portable C version).
import QuakeAssets
import QuakeFoundation

/// One sprite as its spans are drawn: the image and the gradients.
///
/// ``SpriteRasterizer/drawSpans(image:gradients:into:)`` makes one of these for each sprite and hands it to
/// the ``SpriteDrawTarget``, so that a target which keeps its spans for later (a row band) can draw them
/// without the rasterizer's help.
///
/// ```swift
/// let sprite = SpriteDraw(image: image, gradients: gradients)
/// sprite.draw(span, start: start, into: &framebuffer)
/// ```
struct SpriteDraw: Sendable {
    /// The sprite frame's pixels, as palette indices.
    let image: IndexedImage

    /// How the sprite's texture coordinates and depth vary across the screen.
    let gradients: SpriteGradients

    /// Draws one of the sprite's spans into `pixels`, starting at `start`.
    ///
    /// - Parameters:
    ///   - span: The span to draw: its first column and row, and its length in pixels.
    ///   - start: The index in `pixels` of the span's first pixel, which is the row times the row width plus
    ///     the column.
    ///   - pixels: The screen's colour and depth buffers.
    @inline(__always)
    func draw<Pixels: ScreenPixels>(_ span: SpriteSpan, start: Int, into pixels: inout Pixels) {
        SpriteRasterizer.drawSpan(span, start: start, image: image, gradients: gradients, into: &pixels)
    }
}

/// A type that receives a sprite's spans: the screen at once, or `BandDrawRecorder` for the row bands.
///
/// ``SpriteRasterizer/draw(image:points:count:gradients:projection:into:)`` calls ``beginSprite(_:)`` once, then
/// ``drawSpriteSpan(_:start:sprite:)`` for each span that lies on the screen.
///
/// ```swift
/// var rasterizer = SpriteRasterizer()
/// rasterizer.draw(
///     image: image, points: points, count: count, gradients: gradients, projection: projection,
///     into: &framebuffer)
/// ```
protocol SpriteDrawTarget {
    /// The number of pixels in one row of the target.
    var rowWidth: Int { get }

    /// The number of pixels in the whole target.
    var pixelCount: Int { get }

    /// Starts a sprite; the spans that follow belong to it.
    ///
    /// - Parameter sprite: The sprite the following spans belong to.
    mutating func beginSprite(_ sprite: SpriteDraw)

    /// Draws one span, already checked to lie on the screen.
    ///
    /// - Parameters:
    ///   - span: The span's first column and row, and its length in pixels.
    ///   - start: The index of the span's first pixel: the row times ``rowWidth`` plus the column.
    ///   - sprite: The sprite the span belongs to.
    mutating func drawSpriteSpan(_ span: SpriteSpan, start: Int, sprite: SpriteDraw)
}

extension IndexedFramebuffer: SpriteDrawTarget {
    /// Does nothing, because the screen draws each span as it arrives.
    ///
    /// - Parameter sprite: The sprite the following spans belong to, which isn't needed here.
    mutating func beginSprite(_ sprite: SpriteDraw) {}

    /// Draws the span into the screen at once.
    ///
    /// - Parameters:
    ///   - span: The span's first column and row, and its length in pixels.
    ///   - start: The index of the span's first pixel.
    ///   - sprite: The sprite the span belongs to.
    mutating func drawSpriteSpan(_ span: SpriteSpan, start: Int, sprite: SpriteDraw) {
        sprite.draw(span, start: start, into: &self)
    }
}

extension SpriteRasterizer {
    /// The palette index that sprites leave see-through (`TRANSPARENT_COLOR` in `d_iface.h`).
    static let transparentIndex: UInt8 = 255

    /// The number of pixels between perspective corrections.
    static let step: Int32 = 8

    /// The base-2 logarithm of ``step``, for dividing a pixel count by it with a shift.
    static let stepShift: Int32 = 3

    /// Draws every span in the list, with texture coordinates exact every 8 pixels and stepped linearly between.
    ///
    /// Follows WinQuake's `D_SpriteDrawSpans` (`d_sprite.c`). The walk starts at the first span and stops at the
    /// one whose count is ``listEnd``, or at the end of the array. A span with no pixels, a negative column or
    /// row, or an end beyond the target is skipped.
    ///
    /// ```swift
    /// rasterizer.drawSpans(image: image, gradients: gradients, into: &framebuffer)
    /// ```
    ///
    /// - Parameters:
    ///   - image: The sprite frame to sample.
    ///   - gradients: How the sprite's texture coordinates and depth vary across the screen.
    ///   - target: Where the spans are drawn.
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

    /// Draws one span in runs of up to 8 pixels, each run's end found by a perspective divide.
    ///
    /// A pixel is written only when its palette index isn't ``transparentIndex`` and the sprite is at least as
    /// near as what the depth buffer holds. Sprites write their own depth, as WinQuake's `D_SpriteDrawSpans`
    /// does.
    ///
    /// - Parameters:
    ///   - span: The span to draw: its first column and row, and its length in pixels.
    ///   - start: The index in `framebuffer` of the span's first pixel.
    ///   - image: The sprite frame to sample.
    ///   - gradients: How the sprite's texture coordinates and depth vary across the screen.
    ///   - framebuffer: The screen's colour and depth buffers.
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
