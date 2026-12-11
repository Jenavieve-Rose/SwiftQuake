// SPDX-License-Identifier: GPL-2.0-or-later
// WinQuake's D_DrawSurfaces fills every surface's spans on one thread. The port fills them in bands of rows,
// one band per task, so the pixel work spreads across the performance cores; each band writes only its own
// rows, so the picture is the same as one thread's (Docs/performance.md).
import Dispatch

/// The rows of the screen one task fills: the screen and depth buffers, and the rows it may write.
///
/// The buffers are shared by the bands of one frame. A band writes only pixels in `rows`, which no other band
/// holds, so the tasks never touch the same memory.
struct ScreenBand: @unchecked Sendable {
    let pixels: UnsafeMutableBufferPointer<UInt8>
    let depth: UnsafeMutableBufferPointer<Int16>
    let rowWidth: Int
    let rows: Range<Int32>

    /// Where `span` starts in the buffers, or nil if any of its pixels (at least one is drawn) would fall
    /// outside them.
    @inline(__always)
    func start(of span: Span) -> Int? {
        let start = rowWidth * Int(span.v) + Int(span.u)
        guard start >= 0, start + Int(max(span.count, 1)) <= min(pixels.count, depth.count) else { return nil }
        return start
    }

    /// Calls `body` with the whole of `pixels` and `depth` as one band, on this thread.
    static func whole(
        pixels: inout [UInt8], depth: inout [Int16], rowWidth: Int, _ body: (ScreenBand) -> Void
    ) {
        pixels.withUnsafeMutableBufferPointer { pixelBuffer in
            depth.withUnsafeMutableBufferPointer { depthBuffer in
                body(
                    ScreenBand(pixels: pixelBuffer, depth: depthBuffer, rowWidth: rowWidth, rows: Int32.min..<Int32.max)
                )
            }
        }
    }
}

extension IndexedFramebuffer {
    /// The bands a frame is cut into: more than there are cores, so a band of sky and a band of detailed walls
    /// even out, but never under `minimumBandRows` rows.
    static let bandsPerCore = 3
    static let minimumBandRows = 16
    static let coreCount = max(1, ProcessorCores.performance)

    /// The bands `rows` are cut into, top first.
    static func bands(for rows: Range<Int>) -> [Range<Int32>] {
        bandRows(rows, count: max(1, min(coreCount * bandsPerCore, rows.count / minimumBandRows)))
    }

    /// Calls `body` once for each of `bands`, on as many cores as there are bands, and returns when every band
    /// is done.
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

    /// `rows` cut into `count` bands of nearly equal height, top first.
    static func bandRows(_ rows: Range<Int>, count: Int) -> [Range<Int32>] {
        (0..<count).map { index in
            let top = rows.lowerBound + rows.count * index / count
            let bottom = rows.lowerBound + rows.count * (index + 1) / count
            return Int32(top)..<Int32(bottom)
        }
    }
}
