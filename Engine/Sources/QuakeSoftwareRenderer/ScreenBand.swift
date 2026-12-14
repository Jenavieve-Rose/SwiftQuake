// SPDX-License-Identifier: GPL-2.0-or-later
// WinQuake's D_DrawSurfaces fills every surface's spans on one thread. The port fills them in bands of rows,
// one band per task, so the pixel work spreads across the performance cores; each band writes only its own
// rows, so the picture is the same as one thread's (Docs/performance.md).
import Dispatch

/// The rows of the screen one task fills: the screen and depth buffers, and the rows it may write.
///
/// The buffers are shared by the bands of one frame. A band writes only pixels in `rows`, which no other band
/// holds, so the tasks never touch the same memory.
///
/// ``IndexedFramebuffer/withBands(_:_:)`` makes one for each band of a frame and hands it to a task; the
/// span and sprite drawing code takes it as the place to write. The pointers aren't `Sendable`, so the type is
/// marked `@unchecked Sendable` on the strength of the rule above. ``whole(pixels:depth:rowWidth:_:)`` makes a
/// single band that covers every row, for work on one thread.
///
/// ```swift
/// framebuffer.withBands(bands) { index, band in
///     let start = band.start(of: span)
///     // Draw the span's pixels at `start` in band.pixels and band.depth.
/// }
/// ```
struct ScreenBand: @unchecked Sendable {
    /// The frame's palette-index pixels, row after row, `rowWidth` pixels to a row.
    ///
    /// Shared by every band.
    let pixels: UnsafeMutableBufferPointer<UInt8>

    /// The frame's depth buffer, one 16-bit inverse depth for each pixel of ``pixels``.
    ///
    /// Shared by every band.
    let depth: UnsafeMutableBufferPointer<Int16>

    /// The number of pixels in a row of ``pixels`` and ``depth``.
    let rowWidth: Int

    /// The screen rows this band may write, from the first row up to but not including the last.
    let rows: Range<Int32>

    /// Returns where `span` starts in the buffers, or `nil` if any of its pixels (at least one is drawn) would
    /// fall outside them.
    ///
    /// The check is made once for the span, so the per-pixel loops that follow need none.
    ///
    /// - Parameter span: The span to place, with its start column and row and its length.
    /// - Returns: The index in ``pixels`` and ``depth`` of the span's first pixel, or `nil` if the span
    ///   doesn't fit in the buffers.
    @inline(__always)
    func start(of span: Span) -> Int? {
        let start = rowWidth * Int(span.v) + Int(span.u)
        guard start >= 0, start + Int(max(span.count, 1)) <= min(pixels.count, depth.count) else { return nil }
        return start
    }
}

extension IndexedFramebuffer {
    /// The bands a frame is cut into: more than there are cores, so a band of sky and a band of detailed walls
    /// even out, but never under `minimumBandRows` rows.
    static let bandsPerCore = 3

    /// The fewest rows a band may have, so that a short view isn't cut into slivers.
    static let minimumBandRows = 16

    /// The number of cores the bands are spread across: the performance cores, and at least 1.
    static let coreCount = max(1, ProcessorCores.performance)

    /// Returns the bands `rows` are cut into, top first.
    ///
    /// There are `coreCount * bandsPerCore` bands, or fewer when that would leave bands under
    /// ``minimumBandRows`` rows; there is always at least one.
    ///
    /// ```swift
    /// let bands = IndexedFramebuffer.bands(for: viewTop..<viewBottom)
    /// ```
    ///
    /// - Parameter rows: The screen rows to cut up.
    /// - Returns: Consecutive, non-overlapping row ranges that together cover `rows`.
    static func bands(for rows: Range<Int>) -> [Range<Int32>] {
        bandRows(rows, count: max(1, min(coreCount * bandsPerCore, rows.count / minimumBandRows)))
    }

    /// Calls `body` once for each of `bands`, on as many cores as there are bands, and returns when every band
    /// is done.
    ///
    /// Each call to `body` gets a ``ScreenBand`` on the framebuffer's own pixels and depth, limited to that
    /// band's rows. With one band `body` runs on the calling thread. `body` must write only inside its
    /// band's rows, and be safe to run at the same time as the other bands' calls.
    ///
    /// ```swift
    /// framebuffer.withBands(bands) { index, band in draws.draw(band: index, into: band) }
    /// ```
    ///
    /// - Parameters:
    ///   - bands: The row ranges to draw, one for each call, such as the result of ``bands(for:)``.
    ///   - body: Called once for each band, possibly on different threads. Its arguments are the band's
    ///     position in `bands` and the ``ScreenBand`` to write through.
    mutating func withBands(_ bands: [Range<Int32>], _ body: @Sendable (_ index: Int, _ band: ScreenBand) -> Void) {
        let width = self.width
        pixels.withUnsafeMutableBufferPointer { pixelBuffer in
            depth.withUnsafeMutableBufferPointer { depthBuffer in
                let shared = ScreenBand(pixels: pixelBuffer, depth: depthBuffer, rowWidth: width, rows: 0..<0)
                // concurrentPerform returns only when every band is done, so `body` never outlives this call.
                withoutActuallyEscaping(body) { body in
                    let drawBand: @Sendable (Int) -> Void = { index in
                        body(
                            index,
                            ScreenBand(pixels: shared.pixels, depth: shared.depth, rowWidth: width, rows: bands[index]))
                    }
                    if bands.count == 1 {
                        drawBand(0)
                    } else {
                        DispatchQueue.concurrentPerform(iterations: bands.count, execute: drawBand)
                    }
                }
            }
        }
    }

    /// Returns `rows` cut into `count` bands of nearly equal height, top first.
    ///
    /// ```swift
    /// let bands = IndexedFramebuffer.bandRows(0..<100, count: 3)  // [0..<33, 33..<66, 66..<100]
    /// ```
    ///
    /// - Parameters:
    ///   - rows: The screen rows to cut up.
    ///   - count: The number of bands. It must be above zero.
    /// - Returns: `count` consecutive row ranges that together cover `rows`; their heights differ by at most
    ///   one row.
    static func bandRows(_ rows: Range<Int>, count: Int) -> [Range<Int32>] {
        (0..<count).map { index in
            let top = rows.lowerBound + rows.count * index / count
            let bottom = rows.lowerBound + rows.count * (index + 1) / count
            return Int32(top)..<Int32(bottom)
        }
    }
}
