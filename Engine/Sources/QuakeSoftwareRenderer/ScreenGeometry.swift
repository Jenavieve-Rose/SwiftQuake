// SPDX-License-Identifier: GPL-2.0-or-later
// The screen's size and shape follow id Software's WinQuake vid.h (viddef_t: width, height, aspect),
// vid_win.c (VID_SetMode: `vid.aspect = ((float)vid.height / (float)vid.width) * (320.0 / 240.0)`) and
// r_shared.h (MAXWIDTH, MAXHEIGHT). The adapted field of view follows vkQuake's screen.c (AdaptFovx, `fov_adapt`).
import Foundation

/// The screen the renderers draw into: its size in pixels and the shape of the display it is shown on.
///
/// WinQuake's screens were always shown on a 4:3 monitor, so a 320 by 200 pixel is 1.2 times taller than wide
/// and a 640 by 480 one is square. A screen that fills a wide window has a wider display shape instead.
///
/// A renderer holds one value, set from the video mode the player chose. The size is always inside the
/// limits (``maximumWidth``, ``maximumHeight``, and 320 by 200 at the least), so tables sized from them
/// never overflow. ``pixelAspect`` and ``adaptedFieldOfView(_:)`` turn the display shape into the numbers
/// the projection needs, and ``surfaceCacheBytes`` sizes the software renderer's surface cache.
///
/// ```swift
/// renderer.screen = ScreenGeometry(width: 640, height: 480)
/// let aspect = renderer.screen.pixelAspect  // 1: a 640 by 480 pixel is square on a 4:3 display.
/// ```
public struct ScreenGeometry: Sendable, Equatable, Hashable {
    /// The widest screen the renderer allows, in pixels.
    ///
    /// This is `MAXWIDTH`. WinQuake stopped at 1280 by 1024; SwiftQuake's display-matched mode goes to 2040
    /// by 1530, a 4:3 size whose columns still fit the edges' 12.20 fixed point (2047 at most).
    public static let maximumWidth = 2040

    /// The tallest screen the renderer allows, in pixels.
    ///
    /// This is `MAXHEIGHT`; see ``maximumWidth``.
    public static let maximumHeight = 1530

    /// The 4:3 shape of the monitors WinQuake was drawn for.
    public static let classicDisplayAspect = 320.0 / 240.0

    /// WinQuake's own 320 by 200 screen on a 4:3 monitor.
    public static let classic = ScreenGeometry(width: 320, height: 200)

    /// The screen's width in pixels, from 320 to ``maximumWidth``.
    public let width: Int

    /// The screen's height in pixels, from 200 to ``maximumHeight``.
    public let height: Int

    /// The shown picture's width over its height: 4:3 for every WinQuake mode.
    public let displayAspect: Double

    /// Creates a screen `width` by `height` pixels, clamped to the renderer's limits, shown `displayAspect` wide.
    ///
    /// ```swift
    /// let screen = ScreenGeometry(width: 1280, height: 720, displayAspect: 16.0 / 9.0)
    /// ```
    ///
    /// - Parameters:
    ///   - width: The width in pixels. Values outside 320 to ``maximumWidth`` are clamped into that range.
    ///   - height: The height in pixels. Values outside 200 to ``maximumHeight`` are clamped into that range.
    ///   - displayAspect: The shown picture's width over its height. The default is
    ///     ``classicDisplayAspect``.
    public init(width: Int, height: Int, displayAspect: Double = Self.classicDisplayAspect) {
        self.width = min(max(width, 320), Self.maximumWidth)
        self.height = min(max(height, 200), Self.maximumHeight)
        self.displayAspect = displayAspect
    }

    /// How much taller than wide each pixel shows, which WinQuake calls `vid.aspect`.
    ///
    /// It is `height / width * displayAspect`: 1.2 for 320 by 200 on a 4:3 display and 1 for 640 by 480.
    public var pixelAspect: Float {
        Float(Double(Float(height) / Float(width)) * displayAspect)
    }

    /// Returns the horizontal field of view that shows `fieldOfView` across the middle 4:3 of the display.
    ///
    /// This is AdaptFovx. A wide display sees more at the sides rather than less at the top and bottom, and
    /// a narrow one sees less. A 4:3 display, or a `fieldOfView` outside 1 to 179 degrees, comes back
    /// unchanged.
    ///
    /// ```swift
    /// let wide = ScreenGeometry(width: 1280, height: 720, displayAspect: 16.0 / 9.0)
    /// let fov = wide.adaptedFieldOfView(90)  // About 106 degrees.
    /// ```
    ///
    /// - Parameter fieldOfView: The horizontal field of view the player chose, in degrees.
    /// - Returns: The field of view to project with, in degrees.
    public func adaptedFieldOfView(_ fieldOfView: Float) -> Float {
        let ratio = 1 / displayAspect
        guard ratio != 0.75, fieldOfView >= 1, fieldOfView <= 179 else { return fieldOfView }
        let angle = atan(0.75 / ratio * tan(Double(fieldOfView) / 360 * Double.pi))
        return Float(angle * 360 / Double.pi)
    }

    /// The size of the surface cache for this screen, in bytes, as D_SurfaceCacheForRes works it out.
    ///
    /// It is 600 KiB at 320 by 200, and three bytes more for each extra pixel.
    var surfaceCacheBytes: Int {
        let pixels = width * height
        return SurfaceCache.byteBudget + max(0, pixels - 64000) * 3
    }
}
