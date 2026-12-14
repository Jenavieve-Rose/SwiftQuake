// SPDX-License-Identifier: GPL-2.0-or-later
// Follows vkQuake 1.37's r_part_fte.c (PScript_UpdateParticlesSetupTask: oldtime, flurrytime, particle_update_seed).
import QuakeFoundation

/// The state behind the random numbers vkQuake's scripted particle system draws every rendered frame.
///
/// vkQuake draws them whether or not any scripted particle exists (ledger L16). They come from the game's
/// one generator, so QuakeC's later random choices shift with them; the extended profile draws them to keep
/// mods' randomness as vkQuake has it. ``GameClient`` holds one and calls ``advance(time:random:)`` once for
/// each rendered frame after the client has signed on.
///
/// ```swift
/// var clock = ScriptedParticleClock()
/// clock.advance(time: state.time, random: &random)
/// ```
struct ScriptedParticleClock: Sendable {
    /// The scale that turns a generator value into a fraction: the inverse of `COM_RAND_MAX`.
    ///
    /// `frandom` scales the generator's value by it, as the oracle does.
    static let randomScale: Float = 1 / Float(0xFF_FFFF)

    /// The client time of the previous frame (`oldtime`), which C keeps in a static across levels.
    private var lastTime: Float = 0

    /// The time left in the current flurry period, in seconds (`flurrytime`), kept across levels like C.
    private var flurryTime: Float = 0

    /// Advances the clock by one rendered frame, drawing the random numbers vkQuake draws.
    ///
    /// The frame time is the change in `time` since the last call, limited to 0 through 1 second. When the
    /// flurry timer runs out, one number draws a new period of 0.1 to 0.4 seconds; then one number is
    /// drawn for the particle update seed and discarded.
    ///
    /// - Parameters:
    ///   - time: The client's time for this frame, in seconds.
    ///   - random: The game's random generator, which gives up one or two values.
    mutating func advance(time: Double, random: inout QuakeRandomGenerator) {
        let frameTime = Float(min(max(time - Double(lastTime), 0), 1))
        lastTime = Float(time)
        flurryTime -= frameTime
        if flurryTime < 0 {
            let fraction = Float(random.next()) * Self.randomScale
            flurryTime = Float(0.1 + Double(fraction) * 0.3)
        }
        _ = random.next()
    }
}
