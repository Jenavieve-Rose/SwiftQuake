// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake cl_demo.c (CL_TimeDemo_f, CL_FinishTimeDemo).

/// The frames a `timedemo` drew after the demo signed on, and the wall time they took.
struct TimedemoCount: Sendable {
    private var startTime: Double?
    private var latestTime = 0.0
    private var frames = 0

    /// One frame drawn at `realTime`; the first one starts the clock (`td_starttime`).
    mutating func count(at realTime: Double) {
        if startTime == nil { startTime = realTime } else { frames += 1 }
        latestTime = realTime
    }

    /// CL_FinishTimeDemo's line: frames, seconds and frames per second.
    var summary: String {
        let elapsed = latestTime - (startTime ?? latestTime)
        let seconds = elapsed > 0 ? elapsed : 1
        let rate = Double(frames) / seconds
        return "\(frames) frames \(Self.formatted(seconds)) seconds \(Self.formatted(rate)) fps\n"
    }

    // `%5.1f`.
    private static func formatted(_ value: Double) -> String {
        let tenths = Int((value * 10).rounded())
        let text = "\(tenths / 10).\(tenths % 10)"
        return String(repeating: " ", count: max(0, 5 - text.count)) + text
    }
}
