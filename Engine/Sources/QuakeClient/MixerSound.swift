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
    ///
    /// The case is chosen by the source file's stored bits per sample, and the array holds the samples
    /// already stepped to the mixer's rate.
    ///
    /// ```swift
    /// switch sound.samples {
    /// case .eightBit(let values): print(values.count)
    /// case .sixteenBit(let values): print(values.count)
    /// }
    /// ```
    public enum Samples: Sendable, Equatable {
        /// Signed 8-bit samples.
        case eightBit([Int8])

        /// Signed 16-bit samples.
        case sixteenBit([Int16])
    }

    /// The path under `sound/`, as precached.
    public let name: String

    /// The sound's samples at the mixer's rate.
    public let samples: Samples

    /// The number of samples, at the mixer's rate.
    public let length: Int

    /// Where a looping sound restarts, at the mixer's rate; `nil` for a one-shot sound.
    public let loopStart: Int?

    /// Creates a sound stepped to the mixer's rate (`ResampleSfx`).
    ///
    /// The source is read at `rate / mixerRate` source samples for each output sample, in 8.8 fixed point,
    /// so a source at the mixer's rate is copied unchanged. The loop point moves with the rate.
    ///
    /// ```swift
    /// let sound = MixerSound(name: "misc/menu1.wav", effect: effect, mixerRate: SoundMixer.sampleRate)
    /// ```
    ///
    /// - Parameters:
    ///   - name: The path under `sound/`.
    ///   - effect: The sound as read from the game's files.
    ///   - mixerRate: The mixer's sample rate, in samples a second.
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
///
/// ``SoundMixer`` keeps a fixed list of channels. A channel with no ``sound`` is free. Starting a sound
/// fills in a channel; each update recomputes the volumes from the listener's position, and the painter
/// reads ``position`` and the volumes to mix the next samples.
///
/// ```swift
/// var channel = MixerChannel()
/// channel.sound = sound
/// channel.entity = 3
/// channel.entityChannel = 1
/// ```
struct MixerChannel: Sendable {
    /// The sound playing on this channel, or `nil` when the channel is free.
    var sound: MixerSound?

    /// The volume in the left ear, 0–255 after spatialisation; static channels may sum above 255.
    var leftVolume = 0

    /// The volume in the right ear, with the same range as ``leftVolume``.
    var rightVolume = 0

    /// The paint time at which the sound ends or loops.
    var end = 0
    /// The next sample to play.
    var position = 0
    /// The entity that owns the sound, so a new sound can replace the old one.
    var entity = 0

    /// The entity's own sound channel number, so a new sound on it replaces the old one.
    var entityChannel = 0

    /// Where the sound comes from in the world.
    var origin = SIMD3<Float>.zero

    /// Attenuation over the nominal clipping distance.
    var distanceMultiplier: Float = 0
    /// 0–255 before spatialisation.
    var masterVolume = 0
    /// A Boolean value that indicates whether the sound is heard from its place in the world rather than
    /// panned.
    ///
    /// Both ears of such a sound carry the same distance-scaled volume until it is given a voice.
    var isPositional = false
    /// The spatial voice painting this channel, if it has one.
    var voice: Int?
}
