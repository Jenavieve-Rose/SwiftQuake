// SPDX-License-Identifier: GPL-2.0-or-later
// Not in WinQuake: see RenderFrame+Between.swift.
import QuakeClient

/// Works out how far between two host frames a screen refresh falls.
///
/// The host clock lets at most 72 frames a second through, so a 120 Hz screen refreshes twice for each. The
/// refresh that runs a host frame shows the first part of the way to it, and the last one before the next host
/// frame shows it whole. Where every refresh runs a host frame (a 60 Hz screen) frames are shown whole at once.
struct MotionSmoother: Sendable {
    /// The frame before the latest one.
    private(set) var previous: RenderFrame?
    /// Wall time since the latest host frame, and between the last two.
    private var elapsed: Float = 0
    private var period: Float = 0
    private var refresh: Float = 0
    /// Refreshes since the latest host frame that ran none.
    private var extraRefreshes = 0
    private var isBetween = false

    /// How far from `previous` to the latest frame this refresh is.
    var fraction: Float {
        guard isBetween, period > 0 else { return 1 }
        return min((elapsed + refresh) / period, 1)
    }

    /// One screen refresh, `delta` after the last. `replaced` is the frame shown before, when a host frame ran.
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
