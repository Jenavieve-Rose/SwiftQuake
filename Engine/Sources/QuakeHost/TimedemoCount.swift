// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake cl_demo.c (CL_TimeDemo_f, CL_FinishTimeDemo).

/// A count of the frames a `timedemo` drew after the demo signed on, and the wall time they took.
///
/// ``LocalGame`` makes one when the `timedemo` command starts a demo, and calls ``count(at:)`` for every
/// frame the demo draws once its client has signed on. When playback stops it prints ``summary`` to the
/// console, as WinQuake's `CL_FinishTimeDemo` does.
///
/// The first frame counted only starts the clock (`td_starttime`); it isn't one of the frames reported. So
/// five frames a quarter of a second apart report four frames over one second:
///
/// ```swift
/// var count = TimedemoCount()
/// for frame in 0...4 { count.count(at: 10 + Double(frame) * 0.25) }
/// count.summary  // "4 frames   1.0 seconds   4.0 fps\n"
/// ```
struct TimedemoCount: Sendable {
    /// The wall time of the first frame counted, in seconds (`td_starttime`), or `nil` before any frame.
    private var startTime: Double?

    /// The wall time of the latest frame counted, in seconds.
    private var latestTime = 0.0

    /// The number of frames counted after the first.
    private var frames = 0

    /// Counts one frame drawn at `realTime`.
    ///
    /// The first call starts the clock (`td_starttime`) and adds no frame; every later call adds one.
    ///
    /// - Parameter realTime: The wall time the host has run when the frame is drawn, in seconds.
    mutating func count(at realTime: Double) {
        if startTime == nil { startTime = realTime } else { frames += 1 }
        latestTime = realTime
    }

    /// The line `CL_FinishTimeDemo` prints: the frames, the seconds they took and the frames per second.
    ///
    /// The seconds and the rate are each printed as C's `%5.1f`, and the line ends with a newline. When no
    /// time passed between the first frame and the last, the line reports one second, as WinQuake does to
    /// avoid dividing by zero. A count that never saw a frame gives `"0 frames   1.0 seconds   0.0 fps\n"`.
    var summary: String {
        let elapsed = latestTime - (startTime ?? latestTime)
        let seconds = elapsed > 0 ? elapsed : 1
        let rate = Double(frames) / seconds
        return "\(frames) frames \(Self.formatted(seconds)) seconds \(Self.formatted(rate)) fps\n"
    }

    /// Returns `value` in the form of C's `%5.1f`.
    ///
    /// - Parameter value: A number that isn't negative.
    /// - Returns: The number rounded to one decimal place, with spaces on the left to make it at least five
    ///   characters wide: 4 gives `"  4.0"`.
    private static func formatted(_ value: Double) -> String {
        let tenths = Int((value * 10).rounded())
        let text = "\(tenths / 10).\(tenths % 10)"
        return String(repeating: " ", count: max(0, 5 - text.count)) + text
    }
}
