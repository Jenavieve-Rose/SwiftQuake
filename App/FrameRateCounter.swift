// SPDX-License-Identifier: GPL-2.0-or-later
import QuartzCore

/// The frames drawn per second, recounted every half second so the number can be read as it changes.
struct FrameRateCounter {
    private static let interval: CFTimeInterval = 0.5
    private var windowStart: CFTimeInterval?
    private var frames = 0
    private var rate = 0

    /// One frame drawn at `timestamp`; returns the latest rate.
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
