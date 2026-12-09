// SPDX-License-Identifier: GPL-2.0-or-later
// Stands in for the DMA buffer of id Software's WinQuake snd_dma.c (shm->buffer, SNDDMA_GetDMAPos): the
// mixer paints ahead of the position the sound device has played up to.
import Synchronization

/// The ring of stereo 16-bit samples between the mixer and the audio device.
///
/// The game paints at sample frames ahead of `playedFrames`; the device's render callback copies frames
/// out in order and silences what it has played, so a stalled game falls quiet instead of looping old
/// sound. The storage is allocated once. The callback never waits for the lock: if the game is painting at
/// that moment it plays silence for that buffer. It never allocates, does I/O or calls into the game (audit A8.1).
public final class AudioRing: Sendable {
    /// About 1.5 seconds at 11,025 Hz: far more than the mixer's 0.1 second lead.
    public static let frameCapacity = 1 << 14

    private struct Storage: ~Copyable {
        var samples: [Int16]
        var playedFrames = 0
    }

    private let storage: Mutex<Storage>

    public init() {
        storage = Mutex(Storage(samples: [Int16](repeating: 0, count: Self.frameCapacity * 2)))
    }

    /// The device's position: every sample frame it has taken so far (`SNDDMA_GetDMAPos`).
    public var playedFrames: Int {
        storage.withLock { $0.playedFrames }
    }

    /// Paints interleaved left and right samples starting at absolute sample frame `frame`.
    public func write(_ samples: ArraySlice<Int16>, startingAt frame: Int) {
        storage.withLock { storage in
            var index = (frame & (Self.frameCapacity - 1)) * 2
            for sample in samples {
                storage.samples[index] = sample
                index += 1
                if index == storage.samples.count { index = 0 }
            }
        }
    }

    /// The render callback's part: `frameCount` frames as floats in -1...1, one buffer per channel. Returns
    /// `false`, with the buffers silenced, when the game held the lock.
    @discardableResult
    public func render(
        frameCount: Int, left: UnsafeMutableBufferPointer<Float>, right: UnsafeMutableBufferPointer<Float>
    ) -> Bool {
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
}

/// Lets the mixer paint straight into the ring.
public struct AudioRingSink: MixedAudioSink {
    public let ring: AudioRing

    public init(ring: AudioRing) {
        self.ring = ring
    }

    public mutating func write(_ samples: ArraySlice<Int16>, startingAt time: Int) {
        ring.write(samples, startingAt: time)
    }
}

extension GameAudio {
    /// S_Update_: paints from what the device has played up to the mixer's lead, into `ring`.
    public mutating func paint(into ring: AudioRing) {
        var sink = AudioRingSink(ring: ring)
        mixer.paint(soundTime: ring.playedFrames, capacity: AudioRing.frameCapacity / 2, into: &sink)
    }
}
