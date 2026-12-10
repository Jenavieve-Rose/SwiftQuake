// SPDX-License-Identifier: GPL-2.0-or-later
// Loading follows id Software's WinQuake snd_mem.c (S_LoadSound, ResampleSfx): a sound is stepped to the
// mixer's rate once, kept at its stored width, and never touched again.
import QuakeAssets

/// A sound converted to the mixer's sample rate, as `sfxcache_t` holds it.
///
/// A class because the mixer tells sounds apart by identity, as WinQuake compares `sfx_t` pointers: two
/// static channels playing the same sound are combined, and a sound starting twice at once is staggered.
public final class MixerSound: Sendable {
    /// The samples at the stored width: 8-bit sounds stay 8-bit, as with `loadas8bit` off.
    public enum Samples: Sendable, Equatable {
        case eightBit([Int8])
        case sixteenBit([Int16])
    }

    /// The path under `sound/`, as precached.
    public let name: String
    public let samples: Samples
    /// Samples at the mixer's rate.
    public let length: Int
    /// Where a looping sound restarts, at the mixer's rate; `nil` for a one-shot sound.
    public let loopStart: Int?

    /// ResampleSfx: steps through the source at `rate / mixerRate` in 8.8 fixed point.
    public init(name: String, effect: SoundEffect, mixerRate: Int) {
        let stepScale = Float(effect.sampleRate) / Float(mixerRate)
        let outputCount = Int(Float(effect.samples.count) / stepScale)
        self.name = name
        length = outputCount
        loopStart = effect.loopStart.map { Int(Float($0) / stepScale) }
        let isEightBit = effect.storedBitsPerSample == 8
        if stepScale == 1 {
            samples =
                isEightBit
                ? .eightBit(effect.samples.map { Int8(truncatingIfNeeded: $0 >> 8) }) : .sixteenBit(effect.samples)
            return
        }
        let fractionStep = Int(stepScale * 256)
        var widened = [Int16](repeating: 0, count: outputCount)
        var fraction = 0
        for index in widened.indices {
            let source = fraction >> 8
            fraction += fractionStep
            widened[index] = source < effect.samples.count ? effect.samples[source] : 0
        }
        samples = isEightBit ? .eightBit(widened.map { Int8(truncatingIfNeeded: $0 >> 8) }) : .sixteenBit(widened)
    }
}

/// One mixing voice (`channel_t`): a sound, where it has got to and how loud it is in each ear.
struct MixerChannel: Sendable {
    var sound: MixerSound?
    /// 0–255 in each ear after spatialisation; static channels may sum above 255.
    var leftVolume = 0
    var rightVolume = 0
    /// The paint time at which the sound ends or loops.
    var end = 0
    /// The next sample to play.
    var position = 0
    /// The entity and its sound channel, so a new sound can replace the old one.
    var entity = 0
    var entityChannel = 0
    var origin = SIMD3<Float>.zero
    /// Attenuation over the nominal clipping distance.
    var distanceMultiplier: Float = 0
    /// 0–255 before spatialisation.
    var masterVolume = 0
    /// Spatial sound: heard from its place in the world rather than panned, so both ears carry the same
    /// distance-scaled volume until it is given a voice.
    var isPositional = false
    /// The spatial voice painting this channel, if it has one.
    var voice: Int?
}
