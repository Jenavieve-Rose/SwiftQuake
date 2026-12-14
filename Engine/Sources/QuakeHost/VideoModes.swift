// SPDX-License-Identifier: GPL-2.0-or-later
// The software renderer's video modes follow id Software's WinQuake vid_win.c (modelist: three windowed modes,
// then the fullscreen modes, VID_GetModeDescription and VID_GetModeDescription2), with the fullscreen list a
// Mac offers in place of DirectDraw's.

/// An entry of the software renderer's video modes menu: a screen size, in a window or full screen.
///
/// The modes are fixed. ``all`` lists them in the menu's order, and a mode's number is its index in that
/// list. The console variables `vid_mode` and `_vid_default_mode_win` hold mode numbers, and
/// ``current(modeVariable:defaultVariable:)`` turns the two into the number of the mode in use. The video
/// menu draws the list and sets the variables; the app reads the mode to size the software renderer's
/// screen and to choose between a window and full screen.
///
/// The last mode has no size of its own: it takes one from the display (see ``matchesDisplay`` and
/// ``displayMatchedSize(displayWidth:displayHeight:largestHeight:)``).
///
/// ```swift
/// let mode = VideoMode.current(modeVariable: -1, defaultVariable: 9)  // 9: `vid_mode` isn't set yet.
/// let video = VideoMode.all[mode]
/// video.longName  // "1152x864 fullscreen"
/// ```
public struct VideoMode: Sendable, Equatable {
    /// The screen's width in pixels, or 0 for the display-matched mode, whose size comes from the display.
    public let width: Int

    /// The screen's height in pixels, or 0 for the display-matched mode, whose size comes from the display.
    public let height: Int

    /// A Boolean value that indicates whether the mode fills the screen instead of showing in a window.
    public let isFullScreen: Bool

    /// A Boolean value that indicates whether the mode takes its size from the display.
    ///
    /// This is SwiftQuake's own last mode: the largest 4:3 screen the display holds, pillarboxed. WinQuake
    /// has none. The mode's ``width`` and ``height`` are 0, and
    /// ``displayMatchedSize(displayWidth:displayHeight:largestHeight:)`` gives the size to use.
    public var matchesDisplay: Bool { width == 0 }

    /// Creates a mode with a screen size and a place to show it.
    ///
    /// - Parameters:
    ///   - width: The screen's width in pixels, or 0 for a mode that takes its size from the display.
    ///   - height: The screen's height in pixels, or 0 for a mode that takes its size from the display.
    ///   - isFullScreen: `true` for a mode that fills the screen, or `false` for one shown in a window.
    public init(width: Int, height: Int, isFullScreen: Bool) {
        self.width = width
        self.height = height
        self.isFullScreen = isFullScreen
    }

    /// The mode's short name, as the menu's list shows it: `320x200`, or `native 4:3` for the
    /// display-matched mode.
    ///
    /// Follows WinQuake's `VID_GetModeDescription`.
    public var name: String { matchesDisplay ? "native 4:3" : "\(width)x\(height)" }

    /// The mode's name with where it is shown: `320x200 fullscreen` or `640x480 windowed`.
    ///
    /// Follows WinQuake's `VID_GetModeDescription2`. The menu prints it for the current and default modes.
    public var longName: String { name + (isFullScreen ? " fullscreen" : " windowed") }

    /// Every mode, in the menu's order, so that a mode's number is its index here.
    ///
    /// Modes 0 to 2 are windowed and the rest are full screen, as in WinQuake's list. Modes 3 to 14 are
    /// the fullscreen sizes a Mac offers in place of DirectDraw's, and mode 15, the last, is the
    /// display-matched mode.
    public static let all: [VideoMode] =
        [(320, 240), (640, 480), (800, 600)].map { VideoMode(width: $0.0, height: $0.1, isFullScreen: false) }
        + [
            (320, 200), (320, 240), (640, 400), (640, 480), (800, 600), (1024, 768), (1152, 864), (1280, 720),
            (1280, 768), (1280, 800), (1280, 960), (1280, 1024),
        ].map { VideoMode(width: $0.0, height: $0.1, isFullScreen: true) }
        + [VideoMode(width: 0, height: 0, isFullScreen: true)]

    /// Returns the size of the display-matched mode's screen on a display of a given size.
    ///
    /// The screen has as many rows as the display has, up to `largestHeight`, and four thirds as many
    /// columns, so a wide display shows black bars at the sides. A display narrower than 4:3 is limited by
    /// its width instead. The rows are rounded down to a multiple of six, so that the columns come out a
    /// whole multiple of eight, and are never fewer than 240.
    ///
    /// ```swift
    /// let size = VideoMode.displayMatchedSize(displayWidth: 1920, displayHeight: 1080, largestHeight: 1530)
    /// // (width: 1440, height: 1080), with black bars of 240 pixels at each side.
    /// ```
    ///
    /// - Parameters:
    ///   - width: The display's width in pixels.
    ///   - height: The display's height in pixels.
    ///   - largestHeight: The most rows the renderer can draw.
    /// - Returns: The screen's width and height in pixels, in the ratio 4:3.
    public static func displayMatchedSize(
        displayWidth width: Int, displayHeight height: Int, largestHeight: Int
    ) -> (width: Int, height: Int) {
        var rows = min(height, width * 3 / 4, largestHeight)
        rows = max(rows - rows % 6, 240)
        return (rows * 4 / 3, rows)
    }

    /// The number of windowed modes at the start of ``all``.
    public static let windowedCount = 3

    /// The number of the mode a new player starts in: 320x200 full screen.
    ///
    /// This is the default value of `_vid_default_mode_win`, and the mode used when that variable names a
    /// mode that doesn't exist.
    public static let defaultMode = 3

    /// Returns the number of the mode that `vid_mode` and `_vid_default_mode_win` select between them.
    ///
    /// `vid_mode` wins once it names a mode. Until one is chosen it is -1, and the default mode is used. A
    /// default that names no mode gives ``defaultMode``. Each value is truncated to a whole number first.
    ///
    /// ```swift
    /// VideoMode.current(modeVariable: -1, defaultVariable: 9)  // 9
    /// VideoMode.current(modeVariable: 4, defaultVariable: 9)  // 4
    /// VideoMode.current(modeVariable: -1, defaultVariable: 99)  // 3, `VideoMode.defaultMode`
    /// ```
    ///
    /// - Parameters:
    ///   - modeVariable: The value of `vid_mode`.
    ///   - defaultVariable: The value of `_vid_default_mode_win`.
    /// - Returns: An index into ``all``.
    public static func current(modeVariable: Float, defaultVariable: Float) -> Int {
        let mode = Int(modeVariable)
        if mode >= 0, mode < all.count { return mode }
        let fallback = Int(defaultVariable)
        return all.indices.contains(fallback) ? fallback : defaultMode
    }
}

/// The video menus the Options menu can open.
///
/// The software renderer keeps WinQuake's list of video modes; the Metal renderer has a page of display
/// settings instead. The app sets ``GameSession/videoMenu`` to match the renderer in use, and the menus
/// read the choice from ``MenuContext/videoMenu`` when the player opens Video Options.
///
/// ```swift
/// session.videoMenu = display.backend == .software ? .software : .metal
/// ```
public enum VideoMenuKind: Sendable, Equatable {
    /// WinQuake's list of video modes (see ``VideoMode``), for the software renderer.
    case software

    /// The Metal renderer's display settings: full screen, fill, resolution, HUD style, HUD scale and the
    /// status bar's opacity.
    case metal
}

/// The Metal renderer's resolutions, as the video menu offers them.
///
/// The console variable `r_resolution` holds the choice as a number: ``classic`` for the 2D layer's own
/// pixels, ``native`` for one render pixel for each device pixel, or a number of rows. This type has no
/// values of its own; it holds the list the menu steps through (``values``) and the names the menu prints.
///
/// ```swift
/// let next = MetalResolutionChoice.step(1080, by: 1)  // 1200
/// MetalResolutionChoice.name(1080, width: 2880, height: 1800)  // "1728x1080"
/// ```
public enum MetalResolutionChoice {
    /// The value of `r_resolution` that renders with the 2D layer's own pixels, scaled up when shown.
    public static let classic = -1

    /// The value of `r_resolution` that renders one pixel for each device pixel.
    public static let native = 0

    /// Every value the menu offers, in the order the right arrow steps through them.
    ///
    /// The list starts with ``classic``, goes up through the numbers of rows and ends with ``native``.
    public static let values = [classic, 240, 360, 480, 540, 600, 720, 768, 900, 1080, 1200, 1440, 1600, 2160, native]

    /// Returns the value `step` places after `value` in ``values``, wrapping round at either end.
    ///
    /// A value that isn't in the list is treated as ``native``, the last one.
    ///
    /// ```swift
    /// MetalResolutionChoice.step(MetalResolutionChoice.native, by: -1)  // 2160
    /// MetalResolutionChoice.step(MetalResolutionChoice.native, by: 1)  // -1, `classic`
    /// ```
    ///
    /// - Parameters:
    ///   - value: The current value of `r_resolution`.
    ///   - step: The number of places to move: 1 for the next value, or -1 for the one before.
    /// - Returns: The value at the new place.
    /// - Precondition: `step` is no less than `-values.count`.
    public static func step(_ value: Int, by step: Int) -> Int {
        let index = values.firstIndex(of: value) ?? values.count - 1
        return values[(index + step + values.count) % values.count]
    }

    /// Returns the menu's name for a choice, given the size of the window's drawable.
    ///
    /// - ``classic`` is `classic`.
    /// - ``native`` is the drawable's size, such as `2880x1800`, or `native` when the size isn't known.
    /// - A number of rows is the size the render comes to, such as `1728x1080`: the rows, held to the
    ///   drawable's height, and as many columns as the drawable's shape asks. When the size isn't known it
    ///   is the rows alone, such as `1080 lines`.
    ///
    /// ```swift
    /// MetalResolutionChoice.name(1080, width: 2880, height: 1800)  // "1728x1080"
    /// MetalResolutionChoice.name(0, width: 2880, height: 1800)  // "2880x1800"
    /// ```
    ///
    /// - Parameters:
    ///   - value: The value of `r_resolution`.
    ///   - width: The drawable's width in pixels, or 0 when it isn't known.
    ///   - height: The drawable's height in pixels, or 0 when it isn't known.
    /// - Returns: The text the menu prints beside Resolution.
    public static func name(_ value: Int, width: Int, height: Int) -> String {
        switch value {
        case classic: return "classic"
        case native: return width > 0 ? "\(width)x\(height)" : "native"
        default:
            guard height > 0 else { return "\(value) lines" }
            let rows = min(value, height)
            return "\(Int((Double(rows) * Double(width) / Double(height)).rounded()))x\(rows)"
        }
    }
}
