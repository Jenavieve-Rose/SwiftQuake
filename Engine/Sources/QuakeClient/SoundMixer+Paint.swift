// SPDX-License-Identifier: GPL-2.0-or-later
// The per-frame update and the paint loop follow id Software's WinQuake snd_dma.c (S_Update,
// S_UpdateAmbientSounds, S_Update_) and snd_mix.c (S_PaintChannels, SND_PaintChannelFrom8,
// SND_PaintChannelFrom16, S_TransferStereo16, Snd_WriteLinearBlastStereo16), quirks included.

/// A type that receives the mixer's output: interleaved 16-bit stereo, addressed by paint time.
///
/// ``SoundMixer/paint(soundTime:capacity:into:)`` calls ``write(_:startingAt:)`` once for each block it
/// mixes, in order. A sink for spatial sound also implements ``writeVoice(_:samples:startingAt:)``; the
/// default ignores the voices. The app's sink is ``AudioRingSink``, and the tests use sinks that record
/// what they are given.
///
/// ```swift
/// struct Collector: MixedAudioSink {
///     var samples: [Int16] = []
///     mutating func write(_ block: ArraySlice<Int16>, startingAt time: Int) { samples += block }
/// }
/// ```
public protocol MixedAudioSink {
    /// Receives `samples` (left, right, left, …) for the sample frames starting at paint time `time`.
    ///
    /// - Parameters:
    ///   - samples: The block's interleaved stereo samples; two for each sample frame.
    ///   - time: The paint time of the block's first sample frame, in sample frames.
    mutating func write(_ samples: ArraySlice<Int16>, startingAt time: Int)

    /// Receives one spatial voice's mono `samples` for the sample frames starting at paint time `time`.
    ///
    /// - Parameters:
    ///   - voice: The index of the spatial voice.
    ///   - samples: The block's mono samples; one for each sample frame.
    ///   - time: The paint time of the block's first sample frame, in sample frames.
    mutating func writeVoice(_ voice: Int, samples: ArraySlice<Int16>, startingAt time: Int)
}

extension MixedAudioSink {
    /// Ignores the voice, as a sink for WinQuake's stereo mix alone does.
    ///
    /// - Parameters:
    ///   - voice: The index of the spatial voice.
    ///   - samples: The block's mono samples.
    ///   - time: The paint time of the block's first sample frame, in sample frames.
    public mutating func writeVoice(_ voice: Int, samples: ArraySlice<Int16>, startingAt time: Int) {}
}

extension SoundMixer {
    /// Moves the listener, fades the ambients, re-pans every channel and combines identical statics.
    ///
    /// This is `S_Update` without the paint. The ambients fade toward the level of the leaf the listener
    /// is in. Static sounds that play the same sound are folded into the first one's volume, so a
    /// room of torches is mixed once.
    ///
    /// ```swift
    /// mixer.update(listener: listener, ambientLevels: levels, frameTime: frameTime)
    /// ```
    ///
    /// - Parameters:
    ///   - listener: Where the player hears from this frame.
    ///   - ambientLevels: The target volume of each ambient sound, from 0 to 255, or `nil` when there is no
    ///     level and the ambients are left alone.
    ///   - frameTime: The time since the last update, in seconds.
    public mutating func update(listener: SoundListener, ambientLevels: [4 of UInt8]?, frameTime: Double) {
        self.listener = listener
        updateAmbientSounds(levels: ambientLevels, frameTime: frameTime)
        var combine: Int?
        for index in Self.ambientChannelCount..<channelCount where channels[index].sound != nil {
            spatialize(&channels[index])
            // A static heard from its own place is never folded into another.
            guard channels[index].leftVolume != 0 || channels[index].rightVolume != 0,
                index >= Self.firstStaticChannel, !channels[index].isPositional
            else { continue }
            if let target = combine, channels[target].sound === channels[index].sound {
                merge(index, into: target)
                continue
            }
            // The first static playing the same sound takes this one's volume; it may be this channel.
            let first = (Self.firstStaticChannel..<index).first { channels[$0].sound === channels[index].sound }
            combine = first ?? index
            if let first { merge(index, into: first) }
        }
    }

    /// Adds a channel's volumes to another's and silences it.
    ///
    /// - Parameters:
    ///   - index: The channel whose volumes move.
    ///   - target: The channel that receives them.
    private mutating func merge(_ index: Int, into target: Int) {
        channels[target].leftVolume += channels[index].leftVolume
        channels[target].rightVolume += channels[index].rightVolume
        channels[index].leftVolume = 0
        channels[index].rightVolume = 0
    }

    /// Moves each ambient channel's volume toward its target (`S_UpdateAmbientSounds`).
    ///
    /// `host_frametime` is a double and the channel's volume an int, so the steps truncate as in C.
    ///
    /// - Parameters:
    ///   - levels: The target volume of each ambient sound, from 0 to 255, or `nil` to leave them alone.
    ///   - frameTime: The time since the last update, in seconds.
    private mutating func updateAmbientSounds(levels: [4 of UInt8]?, frameTime: Double) {
        guard let levels else { return }
        guard settings.ambientLevel != 0 else {
            for index in 0..<Self.ambientChannelCount { channels[index].sound = nil }
            return
        }
        let step = frameTime * Double(settings.ambientFade)
        for index in 0..<Self.ambientChannelCount {
            var channel = channels[index]
            channel.sound = ambientSounds[index]
            var target = settings.ambientLevel * Float(levels[index])
            if target < 8 { target = 0 }
            if Float(channel.masterVolume) < target {
                channel.masterVolume = Int(Double(channel.masterVolume) + step)
                if Float(channel.masterVolume) > target { channel.masterVolume = Int(target) }
            } else if Float(channel.masterVolume) > target {
                channel.masterVolume = Int(Double(channel.masterVolume) - step)
                if Float(channel.masterVolume) < target { channel.masterVolume = Int(target) }
            }
            channel.leftVolume = channel.masterVolume
            channel.rightVolume = channel.masterVolume
            channels[index] = channel
        }
    }

    /// Mixes sound from where painting stopped to `mixAhead` seconds past `soundTime` (`S_Update_`).
    ///
    /// The mixer paints no more than `capacity` sample frames ahead of `soundTime`. If painting has fallen
    /// behind the output, it skips to `soundTime`. The sink receives the mix in blocks of up to 512 sample
    /// frames.
    ///
    /// ```swift
    /// mixer.paint(soundTime: playing, capacity: 4096, into: &sink)
    /// ```
    ///
    /// - Parameters:
    ///   - soundTime: The sample frame the output is playing now, in paint time.
    ///   - capacity: The most sample frames the sink can take ahead of `soundTime`.
    ///   - sink: Where the mixed blocks are written.
    public mutating func paint(soundTime: Int, capacity: Int, into sink: inout some MixedAudioSink) {
        if paintedTime < soundTime { paintedTime = soundTime }
        assignVoices()
        var endTime = Int(Float(soundTime) + settings.mixAhead * Float(Self.sampleRate))
        if endTime - soundTime > capacity { endTime = soundTime + capacity }
        paintChannels(until: endTime, into: &sink)
    }

    /// Mixes and transfers blocks until painting reaches `endTime` (`S_PaintChannels`).
    ///
    /// - Parameters:
    ///   - endTime: The paint time to stop at.
    ///   - sink: Where each finished block is written.
    private mutating func paintChannels(until endTime: Int, into sink: inout some MixedAudioSink) {
        while paintedTime < endTime {
            let blockEnd = min(endTime, paintedTime + Self.paintBufferSize)
            for index in 0..<(blockEnd - paintedTime) { paintBuffer[index] = .zero }
            let painting = voices.indices.filter { voices[$0].channel != nil }
            for voice in painting {
                for index in 0..<(blockEnd - paintedTime) { voiceBuffers[voice][index] = .zero }
            }
            for index in 0..<channelCount where channels[index].sound != nil {
                guard channels[index].leftVolume != 0 || channels[index].rightVolume != 0 else { continue }
                paintChannel(index, until: blockEnd)
            }
            transfer(until: blockEnd, into: &sink)
            transferVoices(painting, until: blockEnd, into: &sink)
            paintedTime = blockEnd
        }
    }

    /// Mixes one channel's part of a block, looping or stopping at its end.
    ///
    /// WinQuake paints every piece from the start of the block, so the part after a loop point lands over
    /// the part before it.
    ///
    /// - Parameters:
    ///   - index: The channel to mix.
    ///   - blockEnd: The paint time at which the block ends.
    private mutating func paintChannel(_ index: Int, until blockEnd: Int) {
        guard let sound = channels[index].sound else { return }
        var time = paintedTime
        while time < blockEnd {
            let count = (channels[index].end < blockEnd ? channels[index].end : blockEnd) - time
            if count > 0 {
                if let voice = channels[index].voice {
                    Self.paint(&channels[index], sound: sound, count: count, into: &voiceBuffers[voice])
                } else {
                    Self.paint(&channels[index], sound: sound, count: count, into: &paintBuffer)
                }
                time += count
            }
            guard time >= channels[index].end else { continue }
            guard let loopStart = sound.loopStart else {
                channels[index].sound = nil
                return
            }
            channels[index].position = loopStart
            channels[index].end = time + sound.length - loopStart
        }
    }

    /// Adds `count` samples of a channel's sound to a mix buffer and advances the channel.
    ///
    /// An 8-bit sound is scaled as WinQuake's `SND_PaintChannelFrom8` does, with the volumes clamped to
    /// 255; a 16-bit sound as `SND_PaintChannelFrom16` does.
    ///
    /// - Parameters:
    ///   - channel: The channel being mixed; its position moves on by `count`.
    ///   - sound: The channel's sound.
    ///   - count: The number of sample frames to add, starting at the start of the buffer.
    ///   - paintBuffer: The left and right mix for each sample frame, which the samples are added to.
    private static func paint(
        _ channel: inout MixerChannel, sound: MixerSound, count: Int, into paintBuffer: inout [SIMD2<Int32>]
    ) {
        let start = channel.position
        switch sound.samples {
        case .eightBit(let samples):
            // SND_PaintChannelFrom8 clamps the volumes and scales through `snd_scaletable`.
            channel.leftVolume = min(channel.leftVolume, 255)
            channel.rightVolume = min(channel.rightVolume, 255)
            let left = Int32(channel.leftVolume >> 3) * 8
            let right = Int32(channel.rightVolume >> 3) * 8
            for offset in 0..<count {
                let sample = Int32(samples[start + offset])
                paintBuffer[offset] &+= SIMD2(sample * left, sample * right)
            }
        case .sixteenBit(let samples):
            let left = Int32(channel.leftVolume)
            let right = Int32(channel.rightVolume)
            for offset in 0..<count {
                let sample = Int32(samples[start + offset])
                paintBuffer[offset] &+= SIMD2((sample &* left) >> 8, (sample &* right) >> 8)
            }
        }
        channel.position += count
    }

    /// Scales the block by the master volume, clips it to 16 bits and writes it to the sink
    /// (`S_TransferStereo16`).
    ///
    /// - Parameters:
    ///   - blockEnd: The paint time at which the block ends.
    ///   - sink: Where the stereo samples are written.
    private mutating func transfer(until blockEnd: Int, into sink: inout some MixedAudioSink) {
        let scale = Int32(settings.volume * 256)
        let count = blockEnd - paintedTime
        for index in 0..<count {
            let mixed = paintBuffer[index]
            output[index * 2] = Int16(clamping: (mixed.x &* scale) >> 8)
            output[index * 2 + 1] = Int16(clamping: (mixed.y &* scale) >> 8)
        }
        sink.write(output[0..<(count * 2)], startingAt: paintedTime)
    }
}
