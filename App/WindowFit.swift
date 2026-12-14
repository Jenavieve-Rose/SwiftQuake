// SPDX-License-Identifier: GPL-2.0-or-later
import CoreGraphics

/// A windowed game's content size, kept a whole multiple of one unit so the screen fills it with no black bars.
///
/// The unit is the screen's shown size in device pixels, turned into points: for a 320 by 200 mode shown 4:3,
/// 320 by 240 pixels, so 160 by 120 points on a Retina display. Every multiple of it holds the picture exactly.
///
/// `GameView` makes one whenever the screen's shown size or the window's backing scale changes. It uses
/// ``unit`` as the window's resize increment and ``smallestMultiple`` for the minimum size, and asks
/// ``multiple(near:fitting:)`` which multiple to settle on. A multiple counts units across and down, so
/// the content has the same shape as one unit at every size.
///
/// ```swift
/// let fit = WindowFit(pixelWidth: 320, pixelHeight: 240, backingScale: 2)
/// fit.unit  // 160 by 120 points
/// fit.size(multiple: 3)  // 480 by 360 points
/// fit.smallestMultiple  // 2: 320 by 240 points covers the 320 by 200 minimum
/// ```
struct WindowFit: Equatable {
    /// The smallest content size a game window may have, as before.
    static let minimumSize = CGSize(width: 320, height: 200)

    /// One step of the window's content, in points.
    let unit: CGSize

    /// Creates a fit for a screen shown at `pixelWidth` by `pixelHeight` device pixels on a display of
    /// `backingScale` pixels per point.
    ///
    /// The unit is the pixel size divided by the scale. A scale below 1 is treated as 1.
    ///
    /// - Parameters:
    ///   - pixelWidth: The screen's shown width in device pixels.
    ///   - pixelHeight: The screen's shown height in device pixels.
    ///   - backingScale: The window's pixels per point, such as 2 on a Retina display.
    init(pixelWidth: Int, pixelHeight: Int, backingScale: CGFloat) {
        let scale = max(backingScale, 1)
        unit = CGSize(width: CGFloat(pixelWidth) / scale, height: CGFloat(pixelHeight) / scale)
    }

    /// The fewest units that cover the minimum size.
    var smallestMultiple: Int {
        max(
            1, Int((Self.minimumSize.width / unit.width).rounded(.up)),
            Int((Self.minimumSize.height / unit.height).rounded(.up)))
    }

    /// Returns the most units that fit in `space`, but never fewer than the smallest multiple.
    ///
    /// - Parameter space: The room available for the window's content, in points.
    /// - Returns: The largest multiple whose width and height both fit, or ``smallestMultiple`` if that is
    ///   larger.
    func largestMultiple(fitting space: CGSize) -> Int {
        max(smallestMultiple, min(Int(space.width / unit.width), Int(space.height / unit.height)))
    }

    /// Returns the content size `multiple` units across and down.
    ///
    /// - Parameter multiple: The number of units, such as one from ``multiple(near:fitting:)``.
    /// - Returns: The size in points.
    func size(multiple: Int) -> CGSize {
        CGSize(width: unit.width * CGFloat(multiple), height: unit.height * CGFloat(multiple))
    }

    /// Returns the whole multiple nearest `size` by area, within the smallest multiple and what fits in `space`.
    ///
    /// The wanted multiple is the square root of the number of unit areas that `size` covers, rounded to
    /// the nearest whole number, then limited to ``smallestMultiple`` and ``largestMultiple(fitting:)``.
    ///
    /// ```swift
    /// let multiple = fit.multiple(near: window.contentLayoutRect.size, fitting: space)
    /// let content = fit.size(multiple: multiple)
    /// ```
    ///
    /// - Parameters:
    ///   - size: The content size the window has or is wanted at, in points.
    ///   - space: The room available for the window's content, in points.
    /// - Returns: The number of units across and down.
    func multiple(near size: CGSize, fitting space: CGSize) -> Int {
        let wanted = ((size.width / unit.width) * (size.height / unit.height)).squareRoot()
        return min(max(Int(wanted.rounded()), smallestMultiple), largestMultiple(fitting: space))
    }
}
