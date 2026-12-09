// SPDX-License-Identifier: GPL-2.0-or-later
// The screen's size and shape follow id Software's WinQuake vid.h (viddef_t: width, height, aspect),
// vid_win.c (VID_SetMode: `vid.aspect = ((float)vid.height / (float)vid.width) * (320.0 / 240.0)`) and
// r_shared.h (MAXWIDTH, MAXHEIGHT). The adapted field of view follows vkQuake's screen.c (AdaptFovx, `fov_adapt`).
import Foundation

/// The screen the renderers draw into: its size in pixels and the shape of the display it is shown on.
///
/// WinQuake's screens were always shown on a 4:3 monitor, so a 320 by 200 pixel is 1.2 times taller than wide
/// and a 640 by 480 one is square. A screen that fills a wide window has a wider display shape instead.
public struct ScreenGeometry: Sendable, Equatable, Hashable {
    /// `MAXWIDTH` and `MAXHEIGHT`: the largest screen the software renderer's tables cover. WinQuake stopped at
    /// 1280 by 1024; SwiftQuake's display-matched mode goes to 2040 by 1530, a 4:3 size whose columns still fit
    /// the edges' 12.20 fixed point (2047 at most).
    public static let maximumWidth = 2040
    public static let maximumHeight = 1530
    /// The 4:3 shape of the monitors WinQuake was drawn for.
    public static let classicDisplayAspect = 320.0 / 240.0
    /// WinQuake's own 320 by 200 screen on a 4:3 monitor.
    public static let classic = ScreenGeometry(width: 320, height: 200)

    public let width: Int
    public let height: Int
    /// The shown picture's width over its height: 4:3 for every WinQuake mode.
    public let displayAspect: Double

    /// A screen `width` by `height` pixels, clamped to the renderer's limits, shown `displayAspect` wide.
    public init(width: Int, height: Int, displayAspect: Double = Self.classicDisplayAspect) {
        self.width = min(max(width, 320), Self.maximumWidth)
        self.height = min(max(height, 200), Self.maximumHeight)
        self.displayAspect = displayAspect
    }

    /// `vid.aspect`: how much taller than wide each pixel shows.
    public var pixelAspect: Float {
        Float(Double(Float(height) / Float(width)) * displayAspect)
    }

    /// AdaptFovx: the horizontal field of view that shows `fieldOfView` across the middle 4:3 of a wider
    /// (or narrower) display, so a wide screen sees more at the sides rather than less at the top and bottom.
    /// A 4:3 display keeps the number unchanged.
    public func adaptedFieldOfView(_ fieldOfView: Float) -> Float {
        let ratio = 1 / displayAspect
        guard ratio != 0.75, fieldOfView >= 1, fieldOfView <= 179 else { return fieldOfView }
        let angle = atan(0.75 / ratio * tan(Double(fieldOfView) / 360 * Double.pi))
        return Float(angle * 360 / Double.pi)
    }

    /// D_SurfaceCacheForRes: 600 KiB at 320 by 200, and three bytes more for each extra pixel.
    var surfaceCacheBytes: Int {
        let pixels = width * height
        return SurfaceCache.byteBudget + max(0, pixels - 64000) * 3
    }
}
