// SPDX-License-Identifier: GPL-2.0-or-later
// WinQuake drew its 320 by 200 screen for a 4:3 monitor (vid_win.c's 320x200 mode, `vid.aspect`), so each
// pixel was 1.2 times taller than wide. The layout keeps that shape in a window of any size and scale.

/// Where the 320 by 200 screen lands in a window's drawable: the largest 4:3 rectangle that fits, centred,
/// with black bars filling the rest; or, scaled by whole numbers, the largest exact multiple of 320 by 200.
public struct PresentationLayout: Sendable, Equatable {
    /// How the screen is fitted to the window.
    public enum Scaling: String, Sendable, CaseIterable {
        /// The original monitor's shape: 4:3, each pixel 1.2 times taller than wide.
        case aspectCorrect
        /// Square pixels at the largest whole multiple that fits, so every pixel is the same size.
        case integer
    }

    /// The shape of the monitor the screen was drawn for.
    public static let displayAspect = 4.0 / 3.0

    /// The drawable's size in device pixels: the view's size in points times the backing scale.
    public let drawableWidth: Int
    public let drawableHeight: Int
    /// The screen's rectangle inside the drawable, in device pixels.
    public let imageRect: PixelRect

    /// Lays out a view `pointWidth` by `pointHeight` points on a display with `backingScale` pixels per point.
    public init(pointWidth: Double, pointHeight: Double, backingScale: Double, scaling: Scaling = .aspectCorrect) {
        drawableWidth = max(1, Int((pointWidth * backingScale).rounded()))
        drawableHeight = max(1, Int((pointHeight * backingScale).rounded()))
        let width: Int
        let height: Int
        let multiple = min(drawableWidth / ViewProjection.screenWidth, drawableHeight / ViewProjection.screenHeight)
        if scaling == .integer, multiple >= 1 {
            width = ViewProjection.screenWidth * multiple
            height = ViewProjection.screenHeight * multiple
        } else if Double(drawableWidth) <= Double(drawableHeight) * Self.displayAspect {
            width = drawableWidth
            height = max(1, Int((Double(drawableWidth) / Self.displayAspect).rounded()))
        } else {
            height = drawableHeight
            width = max(1, Int((Double(drawableHeight) * Self.displayAspect).rounded()))
        }
        imageRect = PixelRect(
            x: (drawableWidth - width) / 2, y: (drawableHeight - height) / 2, width: width, height: height)
    }

    /// Device pixels per screen pixel, across and down. Down is 1.2 times across, as on the original monitor,
    /// unless scaled by whole numbers, when both are the same.
    public var pixelPitch: SIMD2<Double> {
        SIMD2(
            Double(imageRect.width) / Double(ViewProjection.screenWidth),
            Double(imageRect.height) / Double(ViewProjection.screenHeight))
    }

    /// The screen pixel shown at drawable pixel (`x`, `y`), or nil in the bars around the image.
    public func screenPixel(atDrawableX x: Int, y: Int) -> (x: Int, y: Int)? {
        guard x >= imageRect.x, x < imageRect.right, y >= imageRect.y, y < imageRect.bottom else { return nil }
        let pitch = pixelPitch
        let column = Int((Double(x - imageRect.x) + 0.5) / pitch.x)
        let row = Int((Double(y - imageRect.y) + 0.5) / pitch.y)
        return (min(column, ViewProjection.screenWidth - 1), min(row, ViewProjection.screenHeight - 1))
    }
}
