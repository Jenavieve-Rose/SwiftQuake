// SPDX-License-Identifier: GPL-2.0-or-later
import CryptoKit
import Foundation
import QuakeAssets
import QuakeClient
import QuakeHost
import QuakeTestSupport
import Testing

/// The mixer's channel rules and paint arithmetic on synthetic sounds, and T8.1 against the C mix.
@Suite("Sound mixer")
struct SoundMixerTests {
    /// Collects painted samples by paint time.
    struct Collector: MixedAudioSink {
        var samples: [Int: SIMD2<Int16>] = [:]

        mutating func write(_ samples: ArraySlice<Int16>, startingAt time: Int) {
            for (offset, index) in stride(from: samples.startIndex, to: samples.endIndex, by: 2).enumerated() {
                self.samples[time + offset] = SIMD2(samples[index], samples[index + 1])
            }
        }
    }

    /// A mono PCM WAV with the given samples, optionally looping from `loopStart`.
    static func wave(rate: Int = 11025, bits: Int = 8, samples: [Int], loopStart: Int? = nil) throws -> SoundEffect {
        var data = ByteBuilder()
        for sample in samples {
            if bits == 8 { data.append(UInt8(truncatingIfNeeded: sample + 128)) } else { data.append(Int16(sample)) }
        }
        var chunks = ByteBuilder()
        chunks.append(signature: "fmt ")
        chunks.append(UInt32(16))
        for value: UInt16 in [1, 1] { chunks.append(value) }
        chunks.append(UInt32(rate))
        chunks.append(UInt32(rate * bits / 8))
        for value in [UInt16(bits / 8), UInt16(bits)] { chunks.append(value) }
        if let loopStart {
            chunks.append(signature: "cue ")
            chunks.append(UInt32(28))
            chunks.append(bytes: [UInt8](repeating: 0, count: 24))
            chunks.append(UInt32(loopStart))
        }
        chunks.append(signature: "data")
        chunks.append(UInt32(data.count))
        chunks.append(bytes: data.bytes)
        var file = ByteBuilder()
        file.append(signature: "RIFF")
        file.append(UInt32(chunks.count + 4))
        file.append(signature: "WAVE")
        file.append(bytes: chunks.bytes)
        return try SoundEffect(data: file.data, file: "test.wav")
    }

    static func sound(_ effect: SoundEffect, named name: String = "test") -> MixerSound {
        MixerSound(name: name, effect: effect, mixerRate: SoundMixer.sampleRate)
    }

    @Test("ResampleSfx halves a 22,050 Hz sound by stepping every other sample")
    func resamples() throws {
        let effect = try Self.wave(rate: 22050, bits: 16, samples: [100, 200, 300, 400, 500, 600], loopStart: 2)
        let sound = Self.sound(effect)
        #expect(sound.length == 3)
        #expect(sound.loopStart == 1)
        #expect(sound.samples == .sixteenBit([100, 300, 500]))
    }

    @Test("8-bit sounds keep their width and scale through the 32-step volume table")
    func paintsEightBit() throws {
        var mixer = SoundMixer()
        mixer.viewEntity = 1
        mixer.settings.volume = 1
        let sound = Self.sound(try Self.wave(samples: [64, -64, 127, 0]))
        mixer.startSound(sound, entity: 1, channel: 1, origin: .zero, volume: 1, attenuation: 1)
        var collector = Collector()
        mixer.paint(soundTime: 0, capacity: 4096, into: &collector)
        // Volume 255 >> 3 = 31 steps of 8: 64 * 248 = 15,872 in each ear.
        #expect(collector.samples[0] == SIMD2(15872, 15872))
        #expect(collector.samples[1] == SIMD2(-15872, -15872))
        #expect(collector.samples[2] == SIMD2(31496, 31496))
        #expect(collector.samples[4] == SIMD2(0, 0), "the sound has ended")
    }

    @Test("16-bit sounds are scaled by the volume over 256 and clipped after the master volume")
    func paintsSixteenBit() throws {
        var mixer = SoundMixer()
        mixer.viewEntity = 1
        mixer.settings.volume = 1
        let loud = Self.sound(try Self.wave(bits: 16, samples: [30000, -30000]), named: "loud")
        mixer.startSound(loud, entity: 1, channel: 1, origin: .zero, volume: 1, attenuation: 1)
        mixer.startSound(
            Self.sound(try Self.wave(bits: 16, samples: [30000]), named: "other"), entity: 1, channel: 2,
            origin: .zero, volume: 1, attenuation: 1)
        var collector = Collector()
        mixer.paint(soundTime: 0, capacity: 4096, into: &collector)
        #expect(collector.samples[0] == SIMD2(Int16.max, Int16.max), "two loud sounds clip")
        #expect(collector.samples[1] == SIMD2(-29883, -29883))
    }

    @Test("A sound to the listener's right is louder in the right ear and fades with distance")
    func spatializes() throws {
        var mixer = SoundMixer()
        mixer.settings.volume = 1
        mixer.update(listener: SoundListener(origin: .zero, right: [0, -1, 0]), ambientLevels: nil, frameTime: 0)
        let sound = Self.sound(try Self.wave(samples: [100]))
        mixer.startSound(sound, entity: 5, channel: 1, origin: [0, -500, 0], volume: 1, attenuation: 1)
        var collector = Collector()
        mixer.paint(soundTime: 0, capacity: 4096, into: &collector)
        let sample = try #require(collector.samples[0])
        #expect(sample.y > sample.x)
        #expect(sample.x == 0, "directly to the right, the left ear hears nothing")
    }

    @Test("S_StopSound only searches the first eight channels, as WinQuake does")
    func stopSearchesFirstEightChannels() throws {
        var mixer = SoundMixer()
        mixer.viewEntity = 1
        let sound = Self.sound(try Self.wave(samples: [Int](repeating: 50, count: 4000)))
        for channel in 1...8 {
            mixer.startSound(sound, entity: 1, channel: channel, origin: .zero, volume: 1, attenuation: 1)
        }
        // Channel 8 of entity 1 sits in mixer slot 11, past the first eight.
        mixer.stopSound(entity: 1, channel: 8)
        mixer.stopSound(entity: 1, channel: 1)
        #expect(mixer.audibleChannelCount == 7)
    }

    @Test("Statics of the same sound are combined into the first one")
    func combinesStatics() throws {
        var mixer = SoundMixer()
        let looped = Self.sound(try Self.wave(samples: [Int](repeating: 20, count: 100), loopStart: 0))
        for x: Float in [10, 20, 30] {
            mixer.addStaticSound(looped, origin: [x, 0, 0], volume: 255, attenuation: 64)
        }
        #expect(
            mixer.addStaticSound(Self.sound(try Self.wave(samples: [1])), origin: .zero, volume: 255, attenuation: 64)
                == "Sound test not looped\n")
        mixer.update(listener: SoundListener(), ambientLevels: nil, frameTime: 0)
        #expect(mixer.audibleChannelCount == 1)
    }

    @Test(
        "T8.1: a 512-frame stereo mix of e1m1 matches the C reference byte for byte", .tags(.retailData, .parity),
        .enabled(if: RetailData.isAvailable, "needs Game Files/id1"))
    func matchesReferenceMix() throws {
        let fixtures = ClientFixture.fixtures
        let script = try String(contentsOf: fixtures.appending(path: "e1m1-mix.tsv"), encoding: .utf8)
        let pinned = try String(contentsOf: fixtures.appending(path: "e1m1-mix.sha256"), encoding: .utf8)
        let assets = try GameAssets(directory: try #require(RetailData.directory))
        let mix = try ScriptedMix.mix(script: script, assets: assets)
        #expect(mix.count == 379_992)
        let digest = SHA256.hash(data: Data(mix)).map { String(format: "%02x", $0) }.joined()
        #expect(digest == pinned.split(separator: " ").first.map(String.init))
    }
}
