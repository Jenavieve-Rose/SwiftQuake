// SPDX-License-Identifier: GPL-2.0-or-later
// The 8-bit screen and its depth buffer follow id Software's WinQuake vid.h (viddef_t) and d_init.c
// (d_pzbuffer, d_zwidth).

/// One screen of palette indices with the inverse-depth buffer the 3D view writes beside it.
///
/// WinQuake draws everything as bytes that index the 256-colour palette, so the whole frame is one
/// `[UInt8]` row after row. The depth buffer holds 16-bit inverse depth: larger values are nearer.
///
/// `SoftwareRenderer` owns one framebuffer and makes a new one when the video mode changes. The 3D view
/// writes ``pixels`` and ``depth`` directly; the 2D primitives in the drawing extension (the HUD, console
/// and menus) draw on a canvas that ``overlayScale`` can make smaller than the screen, described by
/// ``canvasWidth``, ``canvasHeight`` and ``canvasOrigin``. `PalettePresenter` expands ``pixels`` through
/// the palette and shows them.
///
/// ```swift
/// var screen = IndexedFramebuffer(width: 320, height: 200)
/// screen.fill(x: 0, y: 0, width: screen.width, height: screen.height, color: 0)
/// let index = screen.offset(x: 10, y: 20)
/// ```
public struct IndexedFramebuffer: Sendable, Equatable {
    /// The width of the screen in pixels.
    public let width: Int

    /// The height of the screen in pixels.
    public let height: Int

    /// Palette indices, `width` bytes per row.
    public var pixels: [UInt8]

    /// Inverse depth, scaled so 0x8000 is one unit away; one entry per pixel.
    public var depth: [Int16]

    /// How many screen pixels each 2D pixel covers, across and down.
    ///
    /// 1 is WinQuake: the 2D layer is drawn pixel for pixel. The 2D primitives take coordinates on the
    /// canvas (``canvasWidth`` by ``canvasHeight``). Setting a value clamps it to at least 1 and to no
    /// more than `width / 320` and `height / 200`, so the canvas is never smaller than 320 by 200.
    public var overlayScale = 1 {
        didSet { overlayScale = max(1, min(overlayScale, width / 320, height / 200)) }
    }

    /// Creates a framebuffer of `width` by `height` pixels with every pixel and depth entry 0.
    ///
    /// - Parameters:
    ///   - width: The width of the screen in pixels.
    ///   - height: The height of the screen in pixels.
    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
        pixels = Array(repeating: 0, count: width * height)
        depth = Array(repeating: 0, count: width * height)
    }

    /// The width of the 2D layer's canvas in canvas pixels.
    ///
    /// The canvas is the whole screen at scale 1, otherwise as many whole scaled pixels as fit.
    public var canvasWidth: Int { width / overlayScale }

    /// The height of the 2D layer's canvas in canvas pixels.
    ///
    /// The canvas is the whole screen at scale 1, otherwise as many whole scaled pixels as fit.
    public var canvasHeight: Int { height / overlayScale }

    /// Where the canvas's corner falls on the screen, in screen pixels.
    ///
    /// It is centred across and kept to the bottom, so the status bar sits on the screen's bottom edge;
    /// the few leftover rows go to the top of the view.
    public var canvasOrigin: (x: Int, y: Int) {
        ((width - canvasWidth * overlayScale) / 2, height - canvasHeight * overlayScale)
    }

    /// Returns the offset of a pixel in ``pixels`` and ``depth``.
    ///
    /// The result isn't range checked: a pixel outside the screen gives an offset that is wrong or out
    /// of bounds.
    ///
    /// ```swift
    /// let framebuffer = IndexedFramebuffer(width: 320, height: 200)
    /// framebuffer.offset(x: 10, y: 2)  // 650
    /// ```
    ///
    /// - Parameters:
    ///   - x: The column, in screen pixels from the left.
    ///   - y: The row, in screen pixels from the top.
    /// - Returns: `y * width + x`.
    @inline(__always)
    public func offset(x: Int, y: Int) -> Int { y * width + x }

    /// Returns the palette indices of a run of whole rows, as the reference harness captures a view stage.
    ///
    /// - Parameter rows: The rows to return, counted from the top of the screen. Both bounds must lie
    ///   between 0 and ``height``.
    /// - Returns: A slice of ``pixels`` that holds `width` bytes for each row.
    public func rows(_ rows: Range<Int>) -> ArraySlice<UInt8> {
        pixels[rows.lowerBound * width..<rows.upperBound * width]
    }
}
