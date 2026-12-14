// SPDX-License-Identifier: GPL-2.0-or-later
// Timing rules follow id Software's WinQuake host.c (Host_FilterTime).

/// Decides when a host frame may run and how much game time it covers.
///
/// Quake runs at most 72 frames per second, and a single frame advances the game by 1 ms to 100 ms.
/// Timedemo playback bypasses the rate limit, and `host_framerate` overrides the frame duration. The
/// caller reports each slice of wall time with ``advance(by:isTimedemo:frameDurationOverride:)``; when that
/// returns `true`, ``frameDuration`` is the game time the frame covers and ``realTime`` is the wall time
/// the clock has seen in total.
///
/// ```swift
/// var clock = HostClock()
/// if clock.advance(by: 1 / 60) {
///     player.advance(delta: clock.frameDuration)
/// }
/// ```
public struct HostClock: Sendable, Equatable {
    /// The least wall time that must pass between two accepted frames, in seconds: 1/72.
    public static let minimumFrameInterval = 1.0 / 72.0

    /// The range a frame's game time is clamped to, in seconds: 1 ms to 100 ms.
    public static let frameDurationRange = 0.001...0.1

    /// Wall time accumulated from every reported delta.
    public private(set) var realTime = 0.0
    /// Game time covered by the most recently accepted frame.
    public private(set) var frameDuration = 0.0

    /// The value of ``realTime`` when the last frame was accepted, or when the partial frame was discarded.
    private var lastAcceptedRealTime = 0.0

    /// Creates a clock at wall time 0 that has accepted no frames.
    public init() {}

    /// Adds elapsed wall time and returns whether a host frame should run now.
    ///
    /// The delta is a `Float` because WinQuake receives it from the platform layer as one. A frame is
    /// accepted once at least ``minimumFrameInterval`` of wall time has built up since the last one, as
    /// WinQuake's `Host_FilterTime` (`host.c`) decides. An accepted frame covers all the time since the
    /// last, clamped to ``frameDurationRange``, unless `frameDurationOverride` is set.
    ///
    /// ```swift
    /// var clock = HostClock()
    /// _ = clock.advance(by: 0.005)           // false: too soon after the start
    /// let ran = clock.advance(by: 0.01)      // true: 15 ms have built up
    /// // clock.frameDuration is now 0.015
    /// ```
    ///
    /// - Parameters:
    ///   - delta: The wall time since the last call, in seconds. A negative or non-finite value is ignored.
    ///   - isTimedemo: Whether a timedemo is playing, which accepts every frame whatever the rate.
    ///   - frameDurationOverride: The `host_framerate` value, in seconds. When it is finite and above 0 it
    ///     replaces the frame's duration, and isn't clamped.
    /// - Returns: `true` if a frame should run now, with ``frameDuration`` updated; otherwise, `false`.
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
    /// Returns `self` limited to `range`.
    ///
    /// - Parameter range: The lowest and highest values allowed.
    /// - Returns: `range.lowerBound` if `self` is below it, `range.upperBound` if above it; otherwise, `self`.
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
