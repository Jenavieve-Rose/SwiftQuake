// SPDX-License-Identifier: GPL-2.0-or-later
// Stands in for the DMA buffer of id Software's WinQuake snd_dma.c (shm->buffer, SNDDMA_GetDMAPos): the
// mixer paints ahead of the position the sound device has played up to.
import Synchronization

/// A ring of 16-bit samples that carries sound from the mixer to the audio device.
///
/// A ring holds either WinQuake's stereo mix or one mono spatial voice (see ``channelCount``). It
/// stands in for the DMA buffer of WinQuake's `snd_dma.c`. Two threads use it:
///
/// - The game paints with ``write(_:startingAt:)``, at sample frames ahead of ``playedFrames``.
/// - The device's render callback copies frames out in order with ``render(frameCount:left:right:)``
///   or ``render(frameCount:mono:)``, and silences what it has played. A stalled game therefore
///   falls quiet instead of looping old sound.
///
/// Sample frames are numbered from 0, the first frame the device took, and never wrap; only the
/// position in the storage does. The storage is allocated once, when the ring is made.
///
/// The callback never waits for the lock: if the game is painting at that moment, it plays silence
/// for that buffer. It never allocates, does I/O or calls into the game (audit A8.1).
///
/// ```swift
/// let ring = AudioRing()
/// ring.write([16384, -16384, 8192, -8192][...], startingAt: 0)
///
/// // Later, in the device's render callback:
/// ring.render(frameCount: count, left: left, right: right)
/// ```
public final class AudioRing: Sendable {
    /// The number of sample frames the ring holds.
    ///
    /// This is about 1.5 seconds at 11,025 Hz: far more than the mixer's 0.1 second lead. It is a
    /// power of two, so that a frame's place in the ring is its number masked with
    /// `frameCapacity - 1`.
    public static let frameCapacity = 1 << 14

    /// The state the lock guards: the samples, and how far the device has played.
    ///
    /// The ring makes one value and keeps it in ``AudioRing/storage``. Both the game's thread and
    /// the audio thread reach it only through that mutex.
    private struct Storage: ~Copyable {
        /// The ring's samples: ``AudioRing/frameCapacity`` frames, each of
        /// ``AudioRing/channelCount`` interleaved samples.
        var samples: [Int16]

        /// The number of sample frames the device has taken so far.
        var playedFrames = 0
    }

    /// The samples and the device's position, behind the lock the two threads share.
    private let storage: Mutex<Storage>

    /// The number of samples in each frame: 2 for the stereo mix, or 1 for a spatial voice.
    public let channelCount: Int

    /// Creates a silent ring whose frames hold `channelCount` samples each.
    ///
    /// ```swift
    /// let ring = AudioRing()
    /// let voiceRing = AudioRing(channelCount: 1)
    /// ```
    ///
    /// - Parameter channelCount: The number of samples in a frame: 2 for the stereo mix, or 1 for a
    ///   spatial voice.
    public init(channelCount: Int = 2) {
        self.channelCount = channelCount
        storage = Mutex(Storage(samples: [Int16](repeating: 0, count: Self.frameCapacity * channelCount)))
    }

    /// The device's position: the number of sample frames it has taken so far.
    ///
    /// The mixer paints ahead of this position, which WinQuake reads with `SNDDMA_GetDMAPos`.
    /// Reading the value waits for the lock.
    public var playedFrames: Int {
        storage.withLock { $0.playedFrames }
    }

    /// Paints interleaved `samples` into the ring, starting at sample frame `frame`.
    ///
    /// Frames the device has already played are dropped, so they aren't heard a lap of the ring
    /// later. The rest replace what the ring held at those frames. The call waits for the lock if
    /// the device is rendering.
    ///
    /// ```swift
    /// ring.write([100, 200, 300, 400][...], startingAt: ring.playedFrames)
    /// ```
    ///
    /// - Parameters:
    ///   - samples: The samples to paint, ``channelCount`` for each frame: left then right for a
    ///     stereo ring.
    ///   - frame: The number of the first frame in `samples`, counted as ``playedFrames`` counts
    ///     them.
    public func write(_ samples: ArraySlice<Int16>, startingAt frame: Int) {
        storage.withLock { storage in
            let late = max(0, min(storage.playedFrames - frame, samples.count / channelCount))
            var index = ((frame + late) & (Self.frameCapacity - 1)) * channelCount
            for sample in samples.dropFirst(late * channelCount) {
                storage.samples[index] = sample
                index += 1
                if index == storage.samples.count { index = 0 }
            }
        }
    }

    /// Copies the next frames of a stereo ring out as floats, for the device's render callback.
    ///
    /// The frames start at ``playedFrames``. Each sample is divided by 32,768, which gives a value
    /// from -1 to just under 1. The frames copied are silenced in the ring, and ``playedFrames``
    /// advances past them.
    ///
    /// The call never waits. When the game holds the lock, it fills both buffers with silence,
    /// leaves ``playedFrames`` alone and returns `false`.
    ///
    /// ```swift
    /// ring.render(
    ///     frameCount: count, left: UnsafeMutableBufferPointer(start: left, count: count),
    ///     right: UnsafeMutableBufferPointer(start: right, count: count))
    /// ```
    ///
    /// - Precondition: ``channelCount`` is 2.
    ///
    /// - Parameters:
    ///   - frameCount: The number of frames the device asks for. Fewer are copied when a buffer is
    ///     shorter than this.
    ///   - left: The buffer that receives the left sample of each frame.
    ///   - right: The buffer that receives the right sample of each frame.
    /// - Returns: `true` if the frames were copied; `false` if the game held the lock and the buffers
    ///   hold silence.
    @discardableResult
    public func render(
        frameCount: Int, left: UnsafeMutableBufferPointer<Float>, right: UnsafeMutableBufferPointer<Float>
    ) -> Bool {
        precondition(channelCount == 2, "a stereo ring")
        let rendered: Bool? = storage.withLockIfAvailable { storage in
            var index = (storage.playedFrames & (Self.frameCapacity - 1)) * 2
            let count = min(frameCount, left.count, right.count)
            for frame in 0..<count {
                left[frame] = Float(storage.samples[index]) / 32768
                right[frame] = Float(storage.samples[index + 1]) / 32768
                storage.samples[index] = 0
                storage.samples[index + 1] = 0
                index += 2
                if index == storage.samples.count { index = 0 }
            }
            storage.playedFrames += count
            return true
        }
        guard rendered == nil else { return true }
        left.update(repeating: 0)
        right.update(repeating: 0)
        return false
    }

    /// Copies the next frames of a mono ring out as floats, for a spatial voice's render callback.
    ///
    /// This is ``render(frameCount:left:right:)`` for a ring of one channel. It silences the frames
    /// it copies and advances ``playedFrames``. It never waits: when the game holds the lock, it
    /// fills `mono` with silence, leaves ``playedFrames`` alone and returns `false`.
    ///
    /// ```swift
    /// ring.render(frameCount: count, mono: UnsafeMutableBufferPointer(start: mono, count: count))
    /// ```
    ///
    /// - Precondition: ``channelCount`` is 1.
    ///
    /// - Parameters:
    ///   - frameCount: The number of frames the device asks for. Fewer are copied when `mono` is
    ///     shorter than this.
    ///   - mono: The buffer that receives each frame's sample, as a value from -1 to just under 1.
    /// - Returns: `true` if the frames were copied; `false` if the game held the lock and the buffer
    ///   holds silence.
    @discardableResult
    public func render(frameCount: Int, mono: UnsafeMutableBufferPointer<Float>) -> Bool {
        precondition(channelCount == 1, "a mono ring")
        let rendered: Bool? = storage.withLockIfAvailable { storage in
            var index = storage.playedFrames & (Self.frameCapacity - 1)
            let count = min(frameCount, mono.count)
            for frame in 0..<count {
                mono[frame] = Float(storage.samples[index]) / 32768
                storage.samples[index] = 0
                index += 1
                if index == storage.samples.count { index = 0 }
            }
            storage.playedFrames += count
            return true
        }
        guard rendered == nil else { return true }
        mono.update(repeating: 0)
        return false
    }
}

/// A sink that lets the mixer paint straight into audio rings.
///
/// ``SoundMixer/paint(soundTime:capacity:into:)`` writes to a ``MixedAudioSink``. This one sends the
/// stereo mix to ``ring`` and each spatial voice to the ring with the same index in ``voices``.
/// ``GameAudio/paint(into:voices:)`` makes one for each paint; other code rarely needs to.
///
/// ```swift
/// var sink = AudioRingSink(ring: ring, voices: voices)
/// mixer.paint(soundTime: ring.playedFrames, capacity: AudioRing.frameCapacity / 2, into: &sink)
/// ```
public struct AudioRingSink: MixedAudioSink {
    /// The stereo ring that receives WinQuake's mix.
    public let ring: AudioRing

    /// The mono rings that receive the spatial voices, indexed by voice number.
    public let voices: [AudioRing]

    /// Creates a sink that paints into `ring` and `voices`.
    ///
    /// - Parameters:
    ///   - ring: The stereo ring for WinQuake's mix.
    ///   - voices: The mono rings for the spatial voices, indexed by voice number. Leave it empty
    ///     when sound isn't spatial.
    public init(ring: AudioRing, voices: [AudioRing] = []) {
        self.ring = ring
        self.voices = voices
    }

    /// Paints the stereo mix into ``ring``.
    ///
    /// - Parameters:
    ///   - samples: The interleaved samples: left, right, left and so on.
    ///   - time: The paint time of the first frame in `samples`, as a sample frame number.
    public mutating func write(_ samples: ArraySlice<Int16>, startingAt time: Int) {
        ring.write(samples, startingAt: time)
    }

    /// Paints one spatial voice's samples into that voice's ring.
    ///
    /// The samples are dropped when ``voices`` has no ring for `voice`.
    ///
    /// - Parameters:
    ///   - voice: The voice's number, an index into ``voices``.
    ///   - samples: The voice's mono samples.
    ///   - time: The paint time of the first frame in `samples`, as a sample frame number.
    public mutating func writeVoice(_ voice: Int, samples: ArraySlice<Int16>, startingAt time: Int) {
        guard voices.indices.contains(voice) else { return }
        voices[voice].write(samples, startingAt: time)
    }
}

extension GameAudio {
    /// Paints the sound the device is about to play into `ring`, and each spatial voice into its
    /// ring in `voices`.
    ///
    /// This is the host's part of WinQuake's `S_Update_` (`snd_dma.c`). The mixer paints from where
    /// it stopped last time up to its lead past the frame the device has played, and never more than
    /// half the ring ahead. Call it once every host frame, after ``hear(_:frameTime:)`` or
    /// ``hearNothing(frameTime:)``.
    ///
    /// ```swift
    /// audio.paint(into: output.ring, voices: isSpatial ? output.voiceRings : [])
    /// ```
    ///
    /// - Parameters:
    ///   - ring: The stereo ring the device plays. Its ``AudioRing/playedFrames`` is the mixer's
    ///     sound time.
    ///   - voices: The mono rings of the spatial voices, indexed by voice number, or empty when
    ///     sound isn't spatial.
    public mutating func paint(into ring: AudioRing, voices: [AudioRing] = []) {
        var sink = AudioRingSink(ring: ring, voices: voices)
        mixer.paint(soundTime: ring.playedFrames, capacity: AudioRing.frameCapacity / 2, into: &sink)
    }
}
