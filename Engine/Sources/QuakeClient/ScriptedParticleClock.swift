// SPDX-License-Identifier: GPL-2.0-or-later
// Follows vkQuake 1.37's r_part_fte.c (PScript_UpdateParticlesSetupTask: oldtime, flurrytime, particle_update_seed).
import QuakeFoundation

/// The random numbers vkQuake's scripted particle system draws every rendered frame, whether or not any scripted
/// particle exists (ledger L16). They come from the game's one generator, so QuakeC's later random choices shift
/// with them; the extended profile draws them to keep mods' randomness as vkQuake has it.
struct ScriptedParticleClock: Sendable {
    /// `COM_RAND_MAX`: `frandom` scales the generator's value by its inverse, as the oracle does.
    static let randomScale: Float = 1 / Float(0xFF_FFFF)

    /// `oldtime` and `flurrytime`, which C keeps in statics across levels.
    private var lastTime: Float = 0
    private var flurryTime: Float = 0

    /// One rendered frame at client time `time`: the flurry timer may draw a new period, then the update seed is
    /// drawn.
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
