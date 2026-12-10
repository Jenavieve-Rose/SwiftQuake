// SPDX-License-Identifier: GPL-2.0-or-later
// SwiftQuake's spatial sound: the mixer paints sounds in the world on mono voices and says where each is.
import QuakeClient
import Testing

@Suite("Spatial sound")
struct SpatialSoundTests {
    /// Collects the stereo mix and each voice by paint time.
    struct Collector: MixedAudioSink {
        var stereo: [Int: SIMD2<Int16>] = [:]
        var voices: [Int: [Int: Int16]] = [:]

        mutating func write(_ samples: ArraySlice<Int16>, startingAt time: Int) {
            for (offset, index) in stride(from: samples.startIndex, to: samples.endIndex, by: 2).enumerated() {
                stereo[time + offset] = SIMD2(samples[index], samples[index + 1])
            }
        }

        mutating func writeVoice(_ voice: Int, samples: ArraySlice<Int16>, startingAt time: Int) {
            for (offset, sample) in samples.enumerated() { voices[voice, default: [:]][time + offset] = sample }
        }
    }

    /// Facing +x with +z up, so -y is to the right, as Quake's angle vectors give for yaw 0.
    static let listener = SoundListener(origin: .zero, right: [0, -1, 0], forward: [1, 0, 0], up: [0, 0, 1])

    static func mixer(voices: Int) -> SoundMixer {
        var mixer = SoundMixer()
        mixer.settings.volume = 1
        // The player is entity 1, as in a game; statics belong to the world, entity 0.
        mixer.viewEntity = 1
        mixer.setSpatialVoices(voices)
        mixer.update(listener: listener, ambientLevels: nil, frameTime: 0)
        return mixer
    }

    static func tone(length: Int = 2000, loops: Bool = false) throws -> MixerSound {
        SoundMixerTests.sound(
            try SoundMixerTests.wave(samples: [Int](repeating: 100, count: length), loopStart: loops ? 0 : nil))
    }

    static func near(_ a: SIMD3<Float>?, _ b: SIMD3<Float>) -> Bool {
        guard let a else { return false }
        return ((a - b) * (a - b)).sum() < 1e-6
    }

    @Test("A sound in the world plays on a voice, not in the stereo mix, aimed where it is")
    func paintsOnVoice() throws {
        var mixer = Self.mixer(voices: 4)
        mixer.startSound(try Self.tone(), entity: 5, channel: 1, origin: [0, -500, 0], volume: 1, attenuation: 1)
        var collector = Collector()
        mixer.paint(soundTime: 0, capacity: 4096, into: &collector)
        #expect(collector.stereo[0] == SIMD2(0, 0))
        let voice = try #require(collector.voices[0]?[0])
        #expect(voice > 0)
        #expect(Self.near(mixer.voiceDirections[0], [1, 0, 0]), "straight to the right")
        #expect(mixer.voiceDirections[1] == nil)
    }

    @Test("Behind and above are told apart, which stereo panning cannot do")
    func directions() throws {
        var mixer = Self.mixer(voices: 4)
        mixer.startSound(try Self.tone(), entity: 5, channel: 1, origin: [-300, 0, 0], volume: 1, attenuation: 1)
        mixer.startSound(try Self.tone(), entity: 6, channel: 1, origin: [0, 0, 300], volume: 1, attenuation: 1)
        var collector = Collector()
        mixer.paint(soundTime: 0, capacity: 4096, into: &collector)
        let directions = mixer.voiceDirections.compactMap(\.self)
        #expect(directions.contains { Self.near($0, [0, 0, -1]) }, "behind")
        #expect(directions.contains { Self.near($0, [0, 1, 0]) }, "above")
    }

    @Test("A voice carries WinQuake's distance falloff: nearer is louder, past the clip distance is silent")
    func keepsFalloff() throws {
        var mixer = Self.mixer(voices: 4)
        mixer.startSound(try Self.tone(), entity: 5, channel: 1, origin: [100, 0, 0], volume: 1, attenuation: 1)
        mixer.startSound(try Self.tone(), entity: 6, channel: 1, origin: [600, 0, 0], volume: 1, attenuation: 1)
        mixer.startSound(try Self.tone(), entity: 7, channel: 1, origin: [1200, 0, 0], volume: 1, attenuation: 1)
        var collector = Collector()
        mixer.paint(soundTime: 0, capacity: 4096, into: &collector)
        let loudness = collector.voices.values.compactMap { $0[0] }.sorted()
        #expect(loudness.count == 2, "the sound beyond 1,000 units gets no voice")
        #expect(loudness[0] < loudness[1])
    }

    @Test("The player's own sounds stay in the stereo mix")
    func viewEntityStaysStereo() throws {
        var mixer = Self.mixer(voices: 4)
        mixer.startSound(try Self.tone(), entity: 1, channel: 1, origin: [0, -500, 0], volume: 1, attenuation: 1)
        var collector = Collector()
        mixer.paint(soundTime: 0, capacity: 4096, into: &collector)
        let sample = try #require(collector.stereo[0])
        #expect(sample.x == sample.y && sample.x > 0)
        #expect(collector.voices.isEmpty)
    }

    @Test("Statics are not combined, and sounds beyond the voices are panned into the stereo mix")
    func overflowPans() throws {
        var mixer = Self.mixer(voices: 2)
        let looped = try Self.tone(length: 100, loops: true)
        for y: Float in [-100, -200, -300] {
            mixer.addStaticSound(looped, origin: [0, y, 0], volume: 255, attenuation: 64)
        }
        mixer.update(listener: Self.listener, ambientLevels: nil, frameTime: 0)
        var collector = Collector()
        mixer.paint(soundTime: 0, capacity: 4096, into: &collector)
        #expect(collector.voices.count == 2)
        let stereo = try #require(collector.stereo[0])
        #expect(stereo.y > stereo.x, "the third, panned to the right as WinQuake would")
    }

    @Test("A freed voice waits out the mix-ahead before another sound gets it")
    func voiceRelease() throws {
        var mixer = Self.mixer(voices: 1)
        mixer.startSound(
            try Self.tone(length: 50), entity: 5, channel: 1, origin: [100, 0, 0], volume: 1, attenuation: 1)
        var collector = Collector()
        mixer.paint(soundTime: 0, capacity: 4096, into: &collector)
        mixer.startSound(try Self.tone(), entity: 6, channel: 1, origin: [0, 100, 0], volume: 1, attenuation: 1)
        mixer.paint(soundTime: 100, capacity: 4096, into: &collector)
        #expect(mixer.voiceDirections[0] == nil, "still releasing, so the new sound is panned")
        #expect((collector.stereo[1150]?.x ?? 0) > 0)
        mixer.paint(soundTime: 3000, capacity: 4096, into: &collector)
        #expect(Self.near(mixer.voiceDirections[0], [-1, 0, 0]), "to the left, once the voice is free")
    }

    @Test("Turning spatial sound off returns to WinQuake's panning")
    func turnsOff() throws {
        var mixer = Self.mixer(voices: 4)
        mixer.startSound(try Self.tone(), entity: 5, channel: 1, origin: [0, -500, 0], volume: 1, attenuation: 1)
        mixer.setSpatialVoices(0)
        var collector = Collector()
        mixer.paint(soundTime: 0, capacity: 4096, into: &collector)
        let sample = try #require(collector.stereo[0])
        #expect(sample.y > 0 && sample.x == 0)
        #expect(collector.voices.isEmpty)
    }

    @Test("A mono ring plays its voice in order and drops frames written after they were played")
    func monoRing() {
        let ring = AudioRing(channelCount: 1)
        var out = [Float](repeating: 9, count: 4)
        _ = out.withUnsafeMutableBufferPointer { ring.render(frameCount: 2, mono: $0) }
        #expect(ring.playedFrames == 2)
        // Frames 0 and 1 are already played: only 2 and 3 land.
        ring.write([1000, 2000, 16384, -16384][...], startingAt: 0)
        _ = out.withUnsafeMutableBufferPointer { ring.render(frameCount: 4, mono: $0) }
        #expect(out == [0.5, -0.5, 0, 0])
    }
}
