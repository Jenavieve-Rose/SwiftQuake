// SPDX-License-Identifier: GPL-2.0-or-later
// The per-frame update and the paint loop follow id Software's WinQuake snd_dma.c (S_Update,
// S_UpdateAmbientSounds, S_Update_) and snd_mix.c (S_PaintChannels, SND_PaintChannelFrom8,
// SND_PaintChannelFrom16, S_TransferStereo16, Snd_WriteLinearBlastStereo16), quirks included.

/// Where mixed audio goes: interleaved 16-bit stereo, addressed by paint time.
public protocol MixedAudioSink {
    /// Receives `samples` (left, right, left, …) for the sample frames starting at paint time `time`.
    mutating func write(_ samples: ArraySlice<Int16>, startingAt time: Int)
    /// Receives one spatial voice's mono `samples` for the sample frames starting at paint time `time`.
    mutating func writeVoice(_ voice: Int, samples: ArraySlice<Int16>, startingAt time: Int)
}

extension MixedAudioSink {
    /// A sink for WinQuake's stereo mix alone ignores spatial voices.
    public mutating func writeVoice(_ voice: Int, samples: ArraySlice<Int16>, startingAt time: Int) {}
}

extension SoundMixer {
    /// S_Update without the paint: moves the listener, fades the ambients toward the level of the leaf the
    /// listener is in (`nil` without a level), re-pans every channel and combines identical statics.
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

    private mutating func merge(_ index: Int, into target: Int) {
        channels[target].leftVolume += channels[index].leftVolume
        channels[target].rightVolume += channels[index].rightVolume
        channels[index].leftVolume = 0
        channels[index].rightVolume = 0
    }

    // S_UpdateAmbientSounds: `host_frametime` is a double and the channel's volume an int.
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

    /// S_Update_: paints from where painting stopped to `mixAhead` seconds past `soundTime`, the sample
    /// frame the output is playing, but no more than `capacity` frames ahead of it.
    public mutating func paint(soundTime: Int, capacity: Int, into sink: inout some MixedAudioSink) {
        if paintedTime < soundTime { paintedTime = soundTime }
        assignVoices()
        var endTime = Int(Float(soundTime) + settings.mixAhead * Float(Self.sampleRate))
        if endTime - soundTime > capacity { endTime = soundTime + capacity }
        paintChannels(until: endTime, into: &sink)
    }

    // S_PaintChannels: blocks of up to 512 sample frames.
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

    // One channel's part of a block, looping or stopping at its end. WinQuake paints every piece from the
    // start of the block, so the part after a loop point lands over the part before it.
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

    // S_TransferStereo16: scaled by the volume and clipped to 16 bits.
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
