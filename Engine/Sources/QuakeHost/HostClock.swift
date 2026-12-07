// SPDX-License-Identifier: GPL-2.0-or-later
// Timing rules follow id Software's WinQuake host.c (Host_FilterTime).

/// Decides when a host frame may run and how much game time it covers.
///
/// Quake runs at most 72 frames per second, and a single frame advances the game by 1 ms to 100 ms.
/// Timedemo playback bypasses the rate limit, and `host_framerate` overrides the frame duration.
public struct HostClock: Sendable, Equatable {
    public static let minimumFrameInterval = 1.0 / 72.0
    public static let frameDurationRange = 0.001...0.1

    /// Wall time accumulated from every reported delta.
    public private(set) var realTime = 0.0
    /// Game time covered by the most recently accepted frame.
    public private(set) var frameDuration = 0.0
    private var lastAcceptedRealTime = 0.0

    public init() {}

    /// Adds elapsed wall time and returns whether a host frame should run now.
    ///
    /// The delta is a `Float` because WinQuake receives it from the platform layer as one.
    public mutating func advance(by delta: Float, isTimedemo: Bool = false, frameDurationOverride: Float = 0) -> Bool {
        guard delta.isFinite, delta >= 0 else { return false }
        realTime += Double(delta)
        let elapsed = realTime - lastAcceptedRealTime
        guard isTimedemo || elapsed >= Self.minimumFrameInterval else { return false }

        lastAcceptedRealTime = realTime
        if frameDurationOverride.isFinite, frameDurationOverride > 0 {
            frameDuration = Double(frameDurationOverride)
        } else {
            frameDuration = elapsed.clamped(to: Self.frameDurationRange)
        }
        return true
    }

    /// Drops a partly accumulated interval, so time spent asleep or unfocused is never simulated.
    public mutating func discardPartialFrame() {
        lastAcceptedRealTime = realTime
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
