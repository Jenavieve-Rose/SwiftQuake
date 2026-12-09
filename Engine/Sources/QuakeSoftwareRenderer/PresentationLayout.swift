// SPDX-License-Identifier: GPL-2.0-or-later
// WinQuake drew every video mode for a 4:3 monitor (vid_win.c, `vid.aspect`), so a 320 by 200 pixel was
// 1.2 times taller than wide. The layout keeps that shape in a window of any size and scale.

/// Where the screen lands in a window's drawable: the largest rectangle of its display shape that fits,
/// centred, with black bars filling the rest; the largest exact multiple of its size; or the whole drawable.
public struct PresentationLayout: Sendable, Equatable {
    /// How the screen is fitted to the window.
    public enum Scaling: String, Sendable, CaseIterable {
        /// The original monitor's shape: 4:3, each pixel 1.2 times taller than wide.
        case aspectCorrect
        /// Square pixels at the largest whole multiple that fits, so every pixel is the same size.
        case integer
        /// The whole drawable, for a screen laid out to the window's own shape.
        case fill
    }

    /// The shape of the monitor the screen was drawn for.
    public static let displayAspect = 4.0 / 3.0

    /// The screen shown: its size in pixels and display shape.
    public let screen: ScreenGeometry

    /// The drawable's size in device pixels: the view's size in points times the backing scale.
    public let drawableWidth: Int
    public let drawableHeight: Int
    /// The screen's rectangle inside the drawable, in device pixels.
    public let imageRect: PixelRect

    /// Lays out a view `pointWidth` by `pointHeight` points on a display with `backingScale` pixels per point.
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

    /// Device pixels per screen pixel, across and down. Down is 1.2 times across, as on the original monitor,
    /// unless scaled by whole numbers, when both are the same.
    public var pixelPitch: SIMD2<Double> {
        SIMD2(
            Double(imageRect.width) / Double(screen.width), Double(imageRect.height) / Double(screen.height))
    }

    /// The screen pixel shown at drawable pixel (`x`, `y`), or nil in the bars around the image.
    public func screenPixel(atDrawableX x: Int, y: Int) -> (x: Int, y: Int)? {
        guard x >= imageRect.x, x < imageRect.right, y >= imageRect.y, y < imageRect.bottom else { return nil }
        let pitch = pixelPitch
        let column = Int((Double(x - imageRect.x) + 0.5) / pitch.x)
        let row = Int((Double(y - imageRect.y) + 0.5) / pitch.y)
        return (min(column, screen.width - 1), min(row, screen.height - 1))
    }
}
