// SPDX-License-Identifier: GPL-2.0-or-later
// The 8-bit screen and its depth buffer follow id Software's WinQuake vid.h (viddef_t) and d_init.c
// (d_pzbuffer, d_zwidth).

/// One screen of palette indices with the inverse-depth buffer the 3D view writes beside it.
///
/// WinQuake draws everything as bytes that index the 256-colour palette, so the whole frame is one
/// `[UInt8]` row after row. The depth buffer holds 16-bit inverse depth: larger values are nearer.
public struct IndexedFramebuffer: Sendable, Equatable {
    public let width: Int
    public let height: Int
    /// Palette indices, `width` bytes per row.
    public var pixels: [UInt8]
    /// Inverse depth, scaled so 0x8000 is one unit away; one entry per pixel.
    public var depth: [Int16]
    /// How many screen pixels each 2D pixel covers, across and down. 1 is WinQuake: the 2D layer is drawn
    /// pixel for pixel. The 2D primitives take coordinates on the canvas (`canvasWidth` by `canvasHeight`).
    public var overlayScale = 1 {
        didSet { overlayScale = max(1, min(overlayScale, width / 320, height / 200)) }
    }

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
        pixels = Array(repeating: 0, count: width * height)
        depth = Array(repeating: 0, count: width * height)
    }

    /// The 2D layer's screen: the whole screen at scale 1, otherwise as many whole scaled pixels as fit.
    public var canvasWidth: Int { width / overlayScale }
    public var canvasHeight: Int { height / overlayScale }
    /// Where the canvas's corner falls on the screen. It is centred across and kept to the bottom, so the
    /// status bar sits on the screen's bottom edge; the few leftover rows go to the top of the view.
    public var canvasOrigin: (x: Int, y: Int) {
        ((width - canvasWidth * overlayScale) / 2, height - canvasHeight * overlayScale)
    }

    /// The offset of a pixel in `pixels` and `depth`.
    @inline(__always)
    public func offset(x: Int, y: Int) -> Int { y * width + x }

    /// The indices of rows `rows`, as the reference harness captures a view stage.
    public func rows(_ rows: Range<Int>) -> ArraySlice<UInt8> {
        pixels[rows.lowerBound * width..<rows.upperBound * width]
    }
}
