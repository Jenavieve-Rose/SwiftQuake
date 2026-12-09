// SPDX-License-Identifier: GPL-2.0-or-later
// The Swift side of Reference/capture.c's `mix` mode: the same scene script played through `SoundMixer`.
import QuakeAssets
import QuakeClient
import QuakeFoundation

/// Mixes a scripted sound scene on a level, as the C reference's `mix` capture does (T8.1).
///
/// The script has one event per line, in frame order: `static`, `start`, `stop` and `local` events, then
/// a `listener` line that ends the frame with `S_Update`. Lines starting with `#` are comments.
public enum ScriptedMix {
    public static let frameRate = 60
    /// The player's entity in the scene.
    public static let viewEntity = 1

    public struct ScriptError: Error, Sendable, CustomStringConvertible {
        public let description: String
    }

    /// Collects the mix as the capture's DMA buffer holds it: little-endian 16-bit stereo from time 0.
    struct Recording: MixedAudioSink {
        var samples: [Int16] = []

        mutating func write(_ samples: ArraySlice<Int16>, startingAt time: Int) {
            let start = time * 2
            if self.samples.count < start + samples.count {
                self.samples += repeatElement(0, count: start + samples.count - self.samples.count)
            }
            self.samples.replaceSubrange(start..<(start + samples.count), with: samples)
        }

        var bytes: [UInt8] {
            samples.flatMap { sample in [UInt8(truncatingIfNeeded: sample), UInt8(truncatingIfNeeded: sample >> 8)] }
        }
    }

    /// Plays `script` on `level` and returns the mix as raw bytes.
    public static func mix(script: String, level: String = "e1m1", assets: GameAssets) throws -> [UInt8] {
        let map = try assets.map(named: level)
        var audio = GameAudio(assets: assets)
        audio.mixer.viewEntity = viewEntity
        var recording = Recording()
        for (number, line) in script.split(separator: "\n").enumerated() where !line.hasPrefix("#") {
            let fields = line.split(separator: "\t").map(String.init)
            guard fields.count >= 2, let frame = Int(fields[1]) else { continue }
            do {
                let event = Event(kind: fields[0], frame: frame, fields: Array(fields.dropFirst(2)))
                try perform(event, audio: &audio, map: map, recording: &recording)
            } catch {
                throw ScriptError(description: "line \(number + 1): \(error)")
            }
        }
        return recording.bytes
    }

    /// One script line: what happens, in which host frame, and its values.
    struct Event {
        let kind: String
        let frame: Int
        let fields: [String]
    }

    private static func perform(
        _ event: Event, audio: inout GameAudio, map: BSPMap, recording: inout Recording
    ) throws {
        let fields = event.fields
        switch event.kind {
        case "static":
            let values = try numbers(fields.dropFirst(), count: 5)
            audio.mixer.addStaticSound(
                try sound(fields.first, in: &audio), origin: SIMD3(values[0], values[1], values[2]),
                volume: values[3], attenuation: values[4])
        case "start":
            let entity = try numbers(fields.prefix(2), count: 2)
            let values = try numbers(fields.dropFirst(3), count: 5)
            audio.mixer.startSound(
                try sound(fields.dropFirst(2).first, in: &audio), entity: Int(entity[0]), channel: Int(entity[1]),
                origin: SIMD3(values[0], values[1], values[2]), volume: Float(Double(values[3]) / 255),
                attenuation: values[4] / 64)
        case "stop":
            let values = try numbers(fields[...], count: 2)
            audio.mixer.stopSound(entity: Int(values[0]), channel: Int(values[1]))
        case "local":
            guard let name = fields.first else { throw ScriptError(description: "missing sound") }
            audio.playLocalSound(name)
        case "listener":
            try listen(fields, frame: event.frame, audio: &audio, map: map, recording: &recording)
        default:
            throw ScriptError(description: "unknown event \(event.kind)")
        }
    }

    // S_Update at the frame's sound time: the output is playing frame `n * 11025 / 60`.
    private static func listen(
        _ fields: [String], frame: Int, audio: inout GameAudio, map: BSPMap, recording: inout Recording
    ) throws {
        let values = try numbers(fields[...], count: 6)
        let origin = SIMD3(values[0], values[1], values[2])
        let axes = CMath.angleVectors(SIMD3(values[3], values[4], values[5]))
        let leaf = map.leafIndex(containing: origin)
        audio.mixer.update(
            listener: SoundListener(origin: origin, right: axes.right), ambientLevels: map.leaves[leaf].ambientLevels,
            frameTime: 1.0 / Double(frameRate))
        audio.mixer.paint(soundTime: frame * SoundMixer.sampleRate / frameRate, capacity: 1 << 19, into: &recording)
    }

    private static func sound(_ name: String?, in audio: inout GameAudio) throws -> MixerSound {
        guard let name, let sound = audio.sound(named: name) else {
            throw ScriptError(description: "cannot load \(name ?? "a sound")")
        }
        return sound
    }

    private static func numbers(_ fields: ArraySlice<String>, count: Int) throws -> [Float] {
        let values = fields.prefix(count).compactMap { Float($0) }
        guard values.count == count else { throw ScriptError(description: "expected \(count) numbers") }
        return values
    }
}
