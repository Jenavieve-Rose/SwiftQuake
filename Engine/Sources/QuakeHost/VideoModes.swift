// SPDX-License-Identifier: GPL-2.0-or-later
// The software renderer's video modes follow id Software's WinQuake vid_win.c (modelist: three windowed modes,
// then the fullscreen modes, VID_GetModeDescription and VID_GetModeDescription2), with the fullscreen list a
// Mac offers in place of DirectDraw's.

/// One entry of the video modes menu: a screen size, in a window or full screen.
public struct VideoMode: Sendable, Equatable {
    /// The screen's size; 0 by 0 for the display-matched mode, whose size comes from the display.
    public let width: Int
    public let height: Int
    public let isFullScreen: Bool
    /// SwiftQuake's own last mode: the largest 4:3 screen the display holds, pillarboxed. WinQuake has none.
    public var matchesDisplay: Bool { width == 0 }

    public init(width: Int, height: Int, isFullScreen: Bool) {
        self.width = width
        self.height = height
        self.isFullScreen = isFullScreen
    }

    /// VID_GetModeDescription: `320x200`.
    public var name: String { matchesDisplay ? "native 4:3" : "\(width)x\(height)" }
    /// VID_GetModeDescription2: `320x200 fullscreen` or `640x480 windowed`.
    public var longName: String { name + (isFullScreen ? " fullscreen" : " windowed") }

    /// Modes 0 to 2 are windowed, the rest full screen, as in WinQuake's list.
    public static let all: [VideoMode] =
        [(320, 240), (640, 480), (800, 600)].map { VideoMode(width: $0.0, height: $0.1, isFullScreen: false) }
        + [
            (320, 200), (320, 240), (640, 400), (640, 480), (800, 600), (1024, 768), (1152, 864), (1280, 720),
            (1280, 768), (1280, 800), (1280, 960), (1280, 1024),
        ].map { VideoMode(width: $0.0, height: $0.1, isFullScreen: true) }
        + [VideoMode(width: 0, height: 0, isFullScreen: true)]

    /// The display-matched mode's screen on a display `width` by `height` pixels: as many rows as the display
    /// has (up to `largestHeight`) and four thirds as many columns, so a wide display shows black bars at the
    /// sides. Rows are a multiple of six so the columns come out a whole multiple of eight.
    public static func displayMatchedSize(
        displayWidth width: Int, displayHeight height: Int, largestHeight: Int
    ) -> (width: Int, height: Int) {
        var rows = min(height, width * 3 / 4, largestHeight)
        rows = max(rows - rows % 6, 240)
        return (rows * 4 / 3, rows)
    }

    public static let windowedCount = 3
    /// `_vid_default_mode_win`'s default: 320x200 full screen.
    public static let defaultMode = 3

    /// The mode `vid_mode` and `_vid_default_mode_win` select: `vid_mode` once set, else the default.
    public static func current(modeVariable: Float, defaultVariable: Float) -> Int {
        let mode = Int(modeVariable)
        if mode >= 0, mode < all.count { return mode }
        let fallback = Int(defaultVariable)
        return all.indices.contains(fallback) ? fallback : defaultMode
    }
}

/// Which video menu the Options menu opens: WinQuake's mode list, or the Metal renderer's display settings.
public enum VideoMenuKind: Sendable, Equatable {
    case software
    case metal
}

/// The Metal renderer's resolutions as the video menu offers them (`r_resolution`): the 2D layer's own pixels,
/// one per device pixel, or a number of rows.
public enum MetalResolutionChoice {
    public static let classic = -1
    public static let native = 0
    public static let values = [classic, 240, 360, 480, 540, 600, 720, 768, 900, 1080, 1200, 1440, 1600, 2160, native]

    /// The value after `value` in the list (or before, for a negative step), wrapping round.
    public static func step(_ value: Int, by step: Int) -> Int {
        let index = values.firstIndex(of: value) ?? values.count - 1
        return values[(index + step + values.count) % values.count]
    }

    /// How the menu names a choice on a drawable `width` by `height` pixels.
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
