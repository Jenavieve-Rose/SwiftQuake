// SPDX-License-Identifier: GPL-2.0-or-later
import QuartzCore

/// The frames drawn per second, recounted every half second so the number can be read as it changes.
///
/// Call ``countFrame(at:)`` once for each frame drawn. The counter counts frames over a window of at least
/// half a second, then works out the rate and starts a new window, so the number that is shown changes twice
/// a second instead of every frame. ``GameController`` uses it for `scr_showfps`.
///
/// ```swift
/// var frameRate = FrameRateCounter()
/// session.framesPerSecond = frameRate.countFrame(at: timestamp)
/// ```
struct FrameRateCounter {
    /// How long a counting window lasts, in seconds.
    private static let interval: CFTimeInterval = 0.5

    /// The timestamp at which the current window began, or `nil` before the first frame.
    private var windowStart: CFTimeInterval?

    /// The frames counted in the current window.
    private var frames = 0

    /// The rate worked out at the end of the last window, in frames per second; 0 until one ends.
    private var rate = 0

    /// Counts one frame drawn at `timestamp`; returns the latest rate.
    ///
    /// The first call only starts the first window and doesn't count the frame. When a window has lasted
    /// at least half a second, the rate becomes the frames counted divided by the elapsed time, rounded to
    /// a whole number, and a new window starts at `timestamp`.
    ///
    /// - Parameter timestamp: The time the frame was drawn, in seconds on the display's clock.
    /// - Returns: The rate from the last finished window, in frames per second; 0 until the first window
    ///   finishes.
    mutating func countFrame(at timestamp: CFTimeInterval) -> Int {
        guard let start = windowStart else {
            windowStart = timestamp
            return rate
        }
        frames += 1
        let elapsed = timestamp - start
        if elapsed >= Self.interval {
            rate = Int((Double(frames) / elapsed).rounded())
            frames = 0
            windowStart = timestamp
        }
        return rate
    }
}
