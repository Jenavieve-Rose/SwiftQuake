// SPDX-License-Identifier: GPL-2.0-or-later
// Stands in for id Software's WinQuake snd_win.c (SNDDMA_Init, SNDDMA_GetDMAPos, SNDDMA_Shutdown): the device
// pulls from the ring the mixer paints, instead of a DirectSound buffer.
import AVFoundation
import QuakeClient

/// The sound device: AVAudioEngine pulling 11,025 Hz stereo from the ring and converting it to the device's
/// rate.
///
/// With spatial sound on, each mixer voice is a mono source placed around the listener by an environment
/// node, rendered for headphones or speakers as the output device suits.
///
/// The render blocks only copy out of the rings and never wait for them (audit A8.1). When the output device
/// changes, the engine is rebuilt on the main actor; until then the game paints ahead as usual.
///
/// ``GameController`` owns one `AudioOutput`. Each frame it paints the mixer's samples into ``ring`` (and,
/// with spatial sound on, into ``voiceRings``) and calls ``place(_:)`` with the voices' directions;
/// ``setSpatial(_:)`` switches between the two arrangements. The focus and sleep handlers call
/// ``pause()``, ``resume()`` and ``restart()``.
///
/// ```swift
/// let output = AudioOutput()
/// output.setSpatial(true)
/// audio.paint(into: output.ring, voices: output.voiceRings)
/// output.place(audio.mixer.voiceDirections)
/// ```
@MainActor
final class AudioOutput {
    /// How many voices spatial sound uses.
    static let spatialVoiceCount = 16

    /// How far from the listener a voice is placed, in metres.
    ///
    /// The mixer has already applied Quake's distance falloff, so the environment adds none; this only sets
    /// the direction.
    private static let voiceDistance: Float = 1

    /// The ring the mixer paints the stereo mix into, which the engine's stereo source node reads.
    let ring = AudioRing()

    /// One mono ring for each spatial voice, which that voice's source node reads.
    ///
    /// There are ``spatialVoiceCount`` of them. They are read only while ``isSpatial`` is `true`.
    let voiceRings = (0..<AudioOutput.spatialVoiceCount).map { _ in AudioRing(channelCount: 1) }

    /// The audio engine that mixes the source nodes and plays them through the output device.
    private let engine = AVAudioEngine()

    /// The stereo source node that reads ``ring``, or `nil` before the first ``restart()`` builds it.
    private var source: AVAudioSourceNode?

    /// The node that places the voices around the listener, or `nil` when spatial sound is off.
    private var environment: AVAudioEnvironmentNode?

    /// The mono source nodes that read ``voiceRings``, in the same order.
    ///
    /// Empty when spatial sound is off.
    private var voiceSources: [AVAudioSourceNode] = []

    /// A Boolean value that indicates whether the voices are connected.
    private(set) var isSpatial = false

    /// The observer that rebuilds the engine when the output device changes, removed on `deinit`.
    private var configurationObserver: (any NSObjectProtocol)?

    /// A Boolean value that indicates whether the engine started the last time ``restart()`` ran.
    ///
    /// It is `false` when there was no output device, in which case the game is silent.
    private(set) var isRunning = false

    /// Creates the sound device and starts it on the current output device.
    ///
    /// It also watches for `AVAudioEngineConfigurationChange`, which arrives when the output device
    /// changes, and calls ``restart()`` then.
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

    /// Connects or disconnects the spatial voices.
    ///
    /// Nothing happens when `isOn` already matches ``isSpatial``; otherwise the engine is rebuilt with
    /// ``restart()``.
    ///
    /// - Parameter isOn: `true` to play each mixer voice from its own placed source, `false` to play the
    ///   stereo mix only.
    func setSpatial(_ isOn: Bool) {
        guard isOn != isSpatial else { return }
        isSpatial = isOn
        restart()
    }

    /// Points each voice the way the mixer says, in AVAudio's space: x right, y up, ahead along -z.
    ///
    /// Each direction is scaled to a fixed distance from the listener. A `nil` entry leaves that voice where
    /// it was. The mixer's `z` is flipped, because its forward is +z.
    ///
    /// - Parameter directions: The direction of each voice from the listener, in the voice's index order.
    ///   Extra entries on either side of the zip with the voices are ignored.
    func place(_ directions: [SIMD3<Float>?]) {
        for (voice, direction) in zip(voiceSources, directions) {
            guard let direction else { continue }
            let point = direction * Self.voiceDistance
            voice.position = AVAudio3DPoint(x: point.x, y: point.y, z: -point.z)
        }
    }

    /// Connects the rings to the current output device, or connects them again.
    ///
    /// A missing device leaves the game silent.
    ///
    /// The engine is stopped, every node is detached and the nodes are built again, with the voices only when
    /// ``isSpatial`` is `true`. ``isRunning`` records whether the engine then started.
    func restart() {
        engine.stop()
        if let source { engine.detach(source) }
        for voice in voiceSources { engine.detach(voice) }
        voiceSources = []
        if let environment { engine.detach(environment) }
        environment = nil
        guard let format = AVAudioFormat(standardFormatWithSampleRate: Double(SoundMixer.sampleRate), channels: 2),
            let monoFormat = AVAudioFormat(standardFormatWithSampleRate: Double(SoundMixer.sampleRate), channels: 1)
        else {
            return
        }
        let node = Self.makeSourceNode(ring: ring, format: format)
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        source = node
        if isSpatial { connectVoices(format: monoFormat) }
        do {
            try engine.start()
            isRunning = true
        } catch {
            isRunning = false
        }
    }

    /// Pauses the engine, as when the window loses focus.
    func pause() { engine.pause() }

    /// Starts the engine again if it isn't running.
    ///
    /// A failure to start is ignored, so the game stays silent until the next ``restart()``.
    func resume() {
        guard !engine.isRunning else { return }
        try? engine.start()
    }

    /// Builds the environment node and one mono source node for each of ``voiceRings``, and connects them.
    ///
    /// The environment node adds no distance falloff, because the mixer has applied Quake's already; it
    /// only turns each voice's position into a direction.
    ///
    /// - Parameter format: The mono format of the voices' source nodes.
    private func connectVoices(format: AVAudioFormat) {
        let environment = AVAudioEnvironmentNode()
        environment.outputType = .auto
        environment.distanceAttenuationParameters.distanceAttenuationModel = .inverse
        environment.distanceAttenuationParameters.rolloffFactor = 0
        environment.listenerPosition = AVAudio3DPoint(x: 0, y: 0, z: 0)
        engine.attach(environment)
        engine.connect(environment, to: engine.mainMixerNode, format: nil)
        for voiceRing in voiceRings {
            let voice = Self.makeVoiceNode(ring: voiceRing, format: format)
            engine.attach(voice)
            engine.connect(voice, to: environment, format: format)
            voice.renderingAlgorithm = .auto
            voice.position = AVAudio3DPoint(x: 0, y: 0, z: -Self.voiceDistance)
            voiceSources.append(voice)
        }
        self.environment = environment
    }

    /// Creates the source node for one spatial voice.
    ///
    /// Its render block, like the stereo one, captures only its ring.
    ///
    /// - Parameters:
    ///   - ring: The mono ring the node reads from.
    ///   - format: The mono format the node renders in.
    /// - Returns: A source node whose render block copies the next frames out of `ring`.
    private nonisolated static func makeVoiceNode(ring: AudioRing, format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { _, _, frameCount, bufferList -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
            guard let first = buffers.first, let mono = first.mData?.assumingMemoryBound(to: Float.self) else {
                return noErr
            }
            let count = Int(frameCount)
            ring.render(frameCount: count, mono: UnsafeMutableBufferPointer(start: mono, count: count))
            return noErr
        }
    }

    /// Creates the source node for the stereo mix.
    ///
    /// The render block runs on the audio thread, so it is built outside the main actor and captures only the
    /// ring.
    ///
    /// - Parameters:
    ///   - ring: The stereo ring the node reads from.
    ///   - format: The stereo format the node renders in.
    /// - Returns: A source node whose render block copies the next frames out of `ring`, and renders nothing
    ///   when the buffer list doesn't hold two channels.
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
