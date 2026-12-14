// SPDX-License-Identifier: GPL-2.0-or-later
// WinQuake drew every video mode for a 4:3 monitor (vid_win.c, `vid.aspect`), so a 320 by 200 pixel was
// 1.2 times taller than wide. The layout keeps that shape in a window of any size and scale.

/// Where the screen lands in a window's drawable: the largest rectangle of its display shape that fits,
/// centred, with black bars filling the rest; the largest exact multiple of its size; or the whole drawable.
///
/// A presenter makes a layout from its view's size whenever the size or the scaling choice changes. The
/// layout's ``imageRect`` says where to draw the screen's pixels, ``pixelPitch`` how large each one is, and
/// ``screenPixel(atDrawableX:y:)`` maps a point in the drawable (a mouse position, say) back to a screen pixel.
/// The ``Scaling`` choice decides the shape: the original monitor's, whole-number multiples, or the whole
/// drawable.
///
/// ```swift
/// let layout = PresentationLayout(pointWidth: 1280, pointHeight: 800, backingScale: 2, scaling: .integer)
/// let target = layout.imageRect
/// let pixel = layout.screenPixel(atDrawableX: 1200, y: 700)
/// ```
public struct PresentationLayout: Sendable, Equatable {
    /// How the screen is fitted to the window.
    ///
    /// The choice is stored by name, so a settings file can hold it.
    public enum Scaling: String, Sendable, CaseIterable {
        /// The original monitor's shape: 4:3, each pixel 1.2 times taller than wide.
        case aspectCorrect

        /// Square pixels at the largest whole multiple that fits, so every pixel is the same size.
        case integer

        /// The whole drawable, for a screen laid out to the window's own shape.
        case fill
    }

    /// The screen shown: its size in pixels and display shape.
    public let screen: ScreenGeometry

    /// The drawable's width in device pixels: the view's width in points times the backing scale, at least 1.
    public let drawableWidth: Int

    /// The drawable's height in device pixels: the view's height in points times the backing scale, at least 1.
    public let drawableHeight: Int

    /// The screen's rectangle inside the drawable, in device pixels.
    public let imageRect: PixelRect

    /// Creates the layout of a view `pointWidth` by `pointHeight` points on a display with `backingScale`
    /// pixels per point.
    ///
    /// ``Scaling/integer`` falls back to the aspect-correct fit when the drawable is smaller than the screen.
    /// The fitted rectangle is centred, and an odd leftover is split with the extra pixel on the right or
    /// bottom.
    ///
    /// - Parameters:
    ///   - pointWidth: The view's width in points.
    ///   - pointHeight: The view's height in points.
    ///   - backingScale: The number of device pixels in a point, such as 2 on a Retina display.
    ///   - scaling: How to fit the screen to the drawable.
    ///   - screen: The screen shown: its size in pixels and display shape.
    public init(
        pointWidth: Double, pointHeight: Double, backingScale: Double, scaling: Scaling = .aspectCorrect,
        screen: ScreenGeometry = .classic
    ) {
        self.screen = screen
        drawableWidth = max(1, Int((pointWidth * backingScale).rounded()))
        drawableHeight = max(1, Int((pointHeight * backingScale).rounded()))
        let width: Int
        let height: Int
        let multiple = min(drawableWidth / screen.width, drawableHeight / screen.height)
        let aspect = screen.displayAspect
        if scaling == .fill {
            width = drawableWidth
            height = drawableHeight
        } else if scaling == .integer, multiple >= 1 {
            width = screen.width * multiple
            height = screen.height * multiple
        } else if Double(drawableWidth) <= Double(drawableHeight) * aspect {
            width = drawableWidth
            height = max(1, Int((Double(drawableWidth) / aspect).rounded()))
        } else {
            height = drawableHeight
            width = max(1, Int((Double(drawableHeight) * aspect).rounded()))
        }
        imageRect = PixelRect(
            x: (drawableWidth - width) / 2, y: (drawableHeight - height) / 2, width: width, height: height)
    }

    /// Device pixels per screen pixel, across and down.
    ///
    /// Down is 1.2 times across, as on the original monitor, unless scaled by whole numbers, when both are
    /// the same.
    public var pixelPitch: SIMD2<Double> {
        SIMD2(
            Double(imageRect.width) / Double(screen.width), Double(imageRect.height) / Double(screen.height))
    }

    /// Returns the screen pixel shown at drawable pixel (`x`, `y`), or `nil` in the bars around the image.
    ///
    /// The result is clamped to the screen's last column and row, so a point on the image's far edge still maps
    /// to a pixel.
    ///
    /// ```swift
    /// if let (column, row) = layout.screenPixel(atDrawableX: mouseX, y: mouseY) { select(column, row) }
    /// ```
    ///
    /// - Parameters:
    ///   - x: The column in the drawable, in device pixels from its left edge.
    ///   - y: The row in the drawable, in device pixels from its top edge.
    /// - Returns: The screen pixel's column and row, or `nil` when the point is outside ``imageRect``.
    public func screenPixel(atDrawableX x: Int, y: Int) -> (x: Int, y: Int)? {
        guard x >= imageRect.x, x < imageRect.right, y >= imageRect.y, y < imageRect.bottom else { return nil }
        let pitch = pixelPitch
        let column = Int((Double(x - imageRect.x) + 0.5) / pitch.x)
        let row = Int((Double(y - imageRect.y) + 0.5) / pitch.y)
        return (min(column, screen.width - 1), min(row, screen.height - 1))
    }
}
