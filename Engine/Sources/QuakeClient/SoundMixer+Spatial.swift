// SPDX-License-Identifier: GPL-2.0-or-later
// Spatial sound is SwiftQuake's own, not WinQuake's: with no voices the mixer is snd_dma.c and snd_mix.c
// exactly. With voices, each sound in the world is painted on its own mono voice, keeping WinQuake's
// channels, volumes and distance falloff, and the app places the voice around the listener.
import QuakeFoundation

/// One mono stream the app positions in 3D.
///
/// The mixer owns a fixed set of voices (see ``SoundMixer/setSpatialVoices(_:)``). It gives a voice to
/// each of the loudest world sounds, paints that sound's channel into the voice's own buffer, and updates
/// the voice's direction every frame so the app can place it around the listener.
struct SpatialVoice: Sendable {
    /// The mixer channel painting on this voice.
    var channel: Int?
    /// The paint time from which the voice may be given out again, once what its last channel painted ahead
    /// has been played, so none of that is heard from the next sound's place.
    var freeAt = 0
    /// Where its channel is from the listener, as a unit vector: right, up, ahead.
    var direction = SIMD3<Float>(0, 0, 1)
}

extension SoundMixer {
    /// Voices beyond this many cost more than they add: Quake rarely has more sounds in earshot.
    public static let maximumSpatialVoices = 32

    /// Switches spatial sound on with `count` voices, or off with 0.
    ///
    /// Every channel is re-panned at the next update; sounds already painted ahead play out as they were.
    /// Nothing changes when `count` equals the number of voices now.
    ///
    /// - Parameter count: The number of voices, clamped to 0 through ``maximumSpatialVoices``.
    public mutating func setSpatialVoices(_ count: Int) {
        let count = min(max(count, 0), Self.maximumSpatialVoices)
        guard count != voices.count else { return }
        for index in channels.indices {
            channels[index].voice = nil
            channels[index].isPositional = false
        }
        voices = [SpatialVoice](repeating: SpatialVoice(freeAt: paintedTime), count: count)
        voiceBuffers = [[SIMD2<Int32>]](
            repeating: [SIMD2<Int32>](repeating: .zero, count: Self.paintBufferSize), count: count)
        for index in Self.ambientChannelCount..<channelCount where channels[index].sound != nil {
            spatialize(&channels[index])
        }
    }

    /// Each voice's direction from the listener (right, up, ahead), or nil when it is silent.
    public var voiceDirections: [SIMD3<Float>?] {
        voices.map { $0.channel == nil ? nil : $0.direction }
    }

    /// The paint time a voice must stay unused after its channel lets it go.
    private var voiceRelease: Int {
        Int(settings.mixAhead * Float(Self.sampleRate)) + Self.paintBufferSize
    }

    /// Lets go of voices whose channels have ended, been replaced or fallen silent; gives voices to the
    /// loudest positional channels without one, panning the rest as WinQuake does; and aims every voice.
    mutating func assignVoices() {
        guard !voices.isEmpty else { return }
        for voice in voices.indices {
            guard let owner = voices[voice].channel else { continue }
            let channel = channels[owner]
            let isHeard = channel.sound != nil && channel.isPositional && channel.leftVolume != 0
            guard channel.voice != voice || !isHeard else { continue }
            if channel.voice == voice { channels[owner].voice = nil }
            voices[voice].channel = nil
            voices[voice].freeAt = paintedTime + voiceRelease
        }
        let waiting = (Self.ambientChannelCount..<channelCount).filter {
            let channel = channels[$0]
            return channel.sound != nil && channel.isPositional && channel.voice == nil && channel.leftVolume != 0
        }
        for index in waiting.sorted(by: { channels[$0].leftVolume > channels[$1].leftVolume }) {
            if let voice = voices.indices.first(where: { voices[$0].channel == nil && voices[$0].freeAt <= paintedTime }
            ) {
                voices[voice].channel = index
                channels[index].voice = voice
            } else {
                pan(&channels[index])
            }
        }
        for voice in voices.indices {
            guard let owner = voices[voice].channel else { continue }
            voices[voice].direction = direction(of: channels[owner].origin)
        }
    }

    /// Returns `origin` seen from the listener as a unit vector: right, up, ahead.
    ///
    /// - Parameter origin: A position in the world.
    /// - Returns: The unit vector from the listener to `origin` in the listener's own axes, or straight
    ///   ahead (0, 0, 1) when `origin` is the listener's own place.
    func direction(of origin: SIMD3<Float>) -> SIMD3<Float> {
        let offset = origin - listener.origin
        let local = SIMD3(
            CMath.dot(listener.right, offset), CMath.dot(listener.up, offset), CMath.dot(listener.forward, offset))
        let length = CMath.length(local)
        return length > 0 ? local / length : SIMD3(0, 0, 1)
    }

    /// Writes each painting voice's block to the sink, scaled by the volume and clipped to 16 bits as the
    /// stereo mix is.
    ///
    /// - Parameters:
    ///   - painting: The indices of the voices that have a channel this block.
    ///   - blockEnd: The paint time at which the block ends.
    ///   - sink: Where each voice's mono samples are written.
    mutating func transferVoices(_ painting: [Int], until blockEnd: Int, into sink: inout some MixedAudioSink) {
        let scale = Int32(settings.volume * 256)
        let count = blockEnd - paintedTime
        for voice in painting {
            for index in 0..<count {
                voiceOutput[index] = Int16(clamping: (voiceBuffers[voice][index].x &* scale) >> 8)
            }
            sink.writeVoice(voice, samples: voiceOutput[0..<count], startingAt: paintedTime)
        }
    }
}
