// SPDX-License-Identifier: GPL-2.0-or-later
import CoreGraphics

/// A windowed game's content size, kept a whole multiple of one unit so the screen fills it with no black bars.
///
/// The unit is the screen's shown size in device pixels, turned into points: for a 320 by 200 mode shown 4:3,
/// 320 by 240 pixels, so 160 by 120 points on a Retina display. Every multiple of it holds the picture exactly.
struct WindowFit: Equatable {
    /// The smallest content size a game window may have, as before.
    static let minimumSize = CGSize(width: 320, height: 200)

    /// One step of the window's content, in points.
    let unit: CGSize

    /// `pixelWidth` by `pixelHeight` device pixels on a display of `backingScale` pixels per point.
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

    /// The most units that fit in `space`, but never fewer than the smallest multiple.
    func largestMultiple(fitting space: CGSize) -> Int {
        max(smallestMultiple, min(Int(space.width / unit.width), Int(space.height / unit.height)))
    }

    /// The content size `multiple` units across and down.
    func size(multiple: Int) -> CGSize {
        CGSize(width: unit.width * CGFloat(multiple), height: unit.height * CGFloat(multiple))
    }

    /// The whole multiple nearest `size` by area, within the smallest multiple and what fits in `space`.
    func multiple(near size: CGSize, fitting space: CGSize) -> Int {
        let wanted = ((size.width / unit.width) * (size.height / unit.height)).squareRoot()
        return min(max(Int(wanted.rounded()), smallestMultiple), largestMultiple(fitting: space))
    }
}
