// SPDX-License-Identifier: GPL-2.0-or-later
// Not in WinQuake: see RenderFrame+Between.swift.
import QuakeClient

/// A clock that works out how far between two host frames a screen refresh falls.
///
/// The host clock lets at most 72 frames a second through, so a 120 Hz screen refreshes twice for each. The
/// refresh that runs a host frame shows the first part of the way to it, and the last one before the next host
/// frame shows it whole. Where every refresh runs a host frame (a 60 Hz screen) frames are shown whole at once.
///
/// ``GameSession`` owns one. It calls ``advance(by:ranFrame:replacing:)`` once for every screen refresh, and
/// when it draws it hands ``previous`` and ``fraction`` to `RenderFrame.drawn(since:fraction:turn:)`, which
/// places the picture that far from the previous frame to the latest one. The smoother only measures time: it
/// never changes a frame, so the game plays the same whether or not the picture is smoothed.
///
/// ```swift
/// let shown = game.latestRenderFrame
/// let frame = host.advance(by: delta, running: &game)
/// smoother.advance(by: delta, ranFrame: frame != nil, replacing: shown)
///
/// // Later, when the screen draws:
/// let picture = latest.drawn(since: smoother.previous, fraction: smoother.fraction, turn: pendingTurn)
/// ```
struct MotionSmoother: Sendable {
    /// The render frame that was on show before the latest host frame ran, or `nil` when there was none.
    ///
    /// The picture moves from this frame toward the latest one as ``fraction`` rises.
    private(set) var previous: RenderFrame?

    /// The wall time from the refresh that ran the latest host frame to the latest refresh, in seconds.
    ///
    /// It is 0 on the refresh that runs a host frame.
    private var elapsed: Float = 0

    /// The wall time between the last two host frames, in seconds.
    private var period: Float = 0

    /// The length of the latest refresh, in seconds.
    ///
    /// ``fraction`` adds it to ``elapsed``, so the last refresh before the next host frame reaches 1.
    private var refresh: Float = 0

    /// The number of refreshes since the latest host frame that ran no host frame.
    private var extraRefreshes = 0

    /// A Boolean value that indicates whether a refresh ran no host frame between the last two host frames.
    ///
    /// While this is `false` every refresh runs a host frame, and each frame is shown whole at once.
    private var isBetween = false

    /// The part of the way from ``previous`` to the latest frame that this refresh shows, from 0 to 1.
    ///
    /// The value is 1, the latest frame whole, when every refresh runs a host frame or when no time passed
    /// between the last two host frames. On a 120 Hz screen it is 0.5 on the refresh that runs a host frame
    /// and 1 on the refresh after it.
    var fraction: Float {
        guard isBetween, period > 0 else { return 1 }
        return min((elapsed + refresh) / period, 1)
    }

    /// Counts one screen refresh, and starts a new period when the refresh ran a host frame.
    ///
    /// Call this once for every refresh, after the host has had the chance to run a frame.
    ///
    /// - Parameters:
    ///   - delta: The wall time since the last refresh, in seconds.
    ///   - ranFrame: `true` if this refresh ran a host frame; otherwise, `false`.
    ///   - replaced: The render frame that was the latest before this refresh, which becomes ``previous``.
    ///     It is evaluated only when `ranFrame` is `true`.
    mutating func advance(by delta: Float, ranFrame: Bool, replacing replaced: @autoclosure () -> RenderFrame?) {
        refresh = delta
        elapsed += delta
        guard ranFrame else {
            extraRefreshes += 1
            return
        }
        previous = replaced()
        isBetween = extraRefreshes > 0
        period = elapsed
        elapsed = 0
        extraRefreshes = 0
    }
}
