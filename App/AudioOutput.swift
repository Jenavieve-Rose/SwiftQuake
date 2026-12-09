// SPDX-License-Identifier: GPL-2.0-or-later
// Stands in for id Software's WinQuake snd_win.c (SNDDMA_Init, SNDDMA_GetDMAPos, SNDDMA_Shutdown): the device
// pulls from the ring the mixer paints, instead of a DirectSound buffer.
import AVFoundation
import QuakeClient

/// The sound device: AVAudioEngine pulling 11,025 Hz stereo from the ring and converting it to the device's rate.
///
/// The render block only copies out of the ring and never waits for it (audit A8.1). When the output device
/// changes, the engine is rebuilt on the main actor; until then the game paints ahead as usual.
@MainActor
final class AudioOutput {
    let ring = AudioRing()
    private let engine = AVAudioEngine()
    private var source: AVAudioSourceNode?
    private var configurationObserver: (any NSObjectProtocol)?
    private(set) var isRunning = false

    init() {
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.restart() }
        }
        restart()
    }

    isolated deinit {
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
        engine.stop()
    }

    /// (Re)connects the ring to the current output device. A missing device leaves the game silent.
    func restart() {
        engine.stop()
        if let source { engine.detach(source) }
        guard let format = AVAudioFormat(standardFormatWithSampleRate: Double(SoundMixer.sampleRate), channels: 2)
        else {
            return
        }
        let node = Self.makeSourceNode(ring: ring, format: format)
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        source = node
        do {
            try engine.start()
            isRunning = true
        } catch {
            isRunning = false
        }
    }

    func pause() { engine.pause() }

    func resume() {
        guard !engine.isRunning else { return }
        try? engine.start()
    }

    /// The render block runs on the audio thread, so it is built outside the main actor and captures only the ring.
    private nonisolated static func makeSourceNode(ring: AudioRing, format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { _, _, frameCount, bufferList -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
            guard buffers.count >= 2,
                let left = buffers[0].mData?.assumingMemoryBound(to: Float.self),
                let right = buffers[1].mData?.assumingMemoryBound(to: Float.self)
            else { return noErr }
            let count = Int(frameCount)
            ring.render(
                frameCount: count, left: UnsafeMutableBufferPointer(start: left, count: count),
                right: UnsafeMutableBufferPointer(start: right, count: count))
            return noErr
        }
    }
}
