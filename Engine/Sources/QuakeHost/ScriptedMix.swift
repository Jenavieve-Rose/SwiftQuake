// SPDX-License-Identifier: GPL-2.0-or-later
// The Swift side of Reference/capture.c's `mix` mode: the same scene script played through `SoundMixer`.
import QuakeAssets
import QuakeClient
import QuakeFoundation

/// Mixes a scripted sound scene on a level, as the C reference's `mix` capture does (T8.1).
///
/// The script has one event per line, in frame order: `static`, `start`, `stop` and `local` events, then
/// a `listener` line that ends the frame with `S_Update`. Lines starting with `#` are comments.
///
/// Each line is tab-separated: the event kind, the host frame, then the event's values.
///
/// - `static`: The sound name, the origin's `x y z`, the volume and the attenuation.
/// - `start`: The entity, the channel, the sound name, the origin's `x y z`, the volume (0 to 255, which
///   is divided by 255) and the attenuation (divided by 64).
/// - `stop`: The entity and the channel.
/// - `local`: The sound name.
/// - `listener`: The listener's origin `x y z` and angles pitch, yaw, roll. The mix is painted up to
///   the frame's sound time.
///
/// ```swift
/// let bytes = try ScriptedMix.mix(script: script, level: "e1m1", assets: assets)
/// ```
public enum ScriptedMix {
    /// The host frames a second the script's frame numbers count, which is 60.
    public static let frameRate = 60

    /// The player's entity in the scene.
    public static let viewEntity = 1

    /// A problem in the script, with the line it was found on.
    ///
    /// ``ScriptedMix/mix(script:level:assets:)`` throws it, naming the one-based line whose event failed.
    public struct ScriptError: Error, Sendable, CustomStringConvertible {
        /// The message, such as `line 3: unknown event jump`.
        public let description: String
    }

    /// Collects the mix as the capture's DMA buffer holds it: little-endian 16-bit stereo from time 0.
    ///
    /// The mixer paints into it with `write(_:startingAt:)`; ``bytes`` is what the capture compares.
    struct Recording: MixedAudioSink {
        /// The interleaved left and right samples painted so far, from sample time 0.
        var samples: [Int16] = []

        /// Stores painted samples at their place in the buffer, growing it with silence when needed.
        ///
        /// - Parameters:
        ///   - samples: The interleaved stereo samples the mixer painted.
        ///   - time: The sample time of the first frame in `samples`, counted in stereo frames.
        mutating func write(_ samples: ArraySlice<Int16>, startingAt time: Int) {
            let start = time * 2
            if self.samples.count < start + samples.count {
                self.samples += repeatElement(0, count: start + samples.count - self.samples.count)
            }
            self.samples.replaceSubrange(start..<(start + samples.count), with: samples)
        }

        /// The samples as little-endian 16-bit bytes, the layout of the capture's DMA buffer.
        var bytes: [UInt8] {
            samples.flatMap { sample in [UInt8(truncatingIfNeeded: sample), UInt8(truncatingIfNeeded: sample >> 8)] }
        }
    }

    /// Plays `script` on `level` and returns the mix as raw bytes.
    ///
    /// Lines that start with `#`, have fewer than two fields or have a frame that isn't a number are
    /// skipped. The rest run in order, and each `listener` event paints the mix up to its frame.
    ///
    /// ```swift
    /// let bytes = try ScriptedMix.mix(script: "listener\t1\t0\t0\t0\t0\t0\t0", assets: assets)
    /// ```
    ///
    /// - Parameters:
    ///   - script: The scene script, one event a line.
    ///   - level: The name of the level whose leaves give the ambient sound levels.
    ///   - assets: The game's data, which supplies the level and the sounds.
    /// - Returns: The mix as little-endian 16-bit stereo bytes, from sample time 0.
    /// - Throws: ``ScriptError`` for an unknown event, a missing sound or too few numbers; or the error
    ///   from loading `level`.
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
    ///
    /// ``ScriptedMix/mix(script:level:assets:)`` splits each line at tabs into one of these and hands it to
    /// `perform`, which reads the fields according to the kind.
    struct Event {
        /// The first field: `static`, `start`, `stop`, `local` or `listener`.
        let kind: String

        /// The host frame the event happens in, counted at ``ScriptedMix/frameRate``.
        let frame: Int

        /// The fields after the kind and the frame, in the order the kind lists them.
        let fields: [String]
    }

    /// Carries out one script event on the mixer.
    ///
    /// - Parameters:
    ///   - event: The event to run.
    ///   - audio: The audio state whose mixer receives the event.
    ///   - map: The level, for the listener's leaf.
    ///   - recording: Where a `listener` event paints the mix.
    /// - Throws: ``ScriptError`` when the event is unknown or its fields are missing or invalid.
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

    /// Runs `S_Update` at the frame's sound time and paints the mix up to it.
    ///
    /// The output is playing sample frame `n * 11025 / 60` for host frame `n`.
    ///
    /// - Parameters:
    ///   - fields: The listener's origin `x y z`, then its angles pitch, yaw and roll.
    ///   - frame: The host frame, which sets the sound time painted to.
    ///   - audio: The audio state whose mixer is updated.
    ///   - map: The level, whose leaf at the origin gives the ambient levels.
    ///   - recording: Where the painted samples go.
    /// - Throws: ``ScriptError`` when `fields` doesn't have six numbers.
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

    /// Returns the loaded sound called `name`.
    ///
    /// - Parameters:
    ///   - name: The sound's name, or `nil` when the script left it out.
    ///   - audio: The audio state that loads sounds.
    /// - Returns: The sound ready for the mixer.
    /// - Throws: ``ScriptError`` when `name` is `nil` or the sound can't be loaded.
    private static func sound(_ name: String?, in audio: inout GameAudio) throws -> MixerSound {
        guard let name, let sound = audio.sound(named: name) else {
            throw ScriptError(description: "cannot load \(name ?? "a sound")")
        }
        return sound
    }

    /// Reads the first `count` fields as numbers.
    ///
    /// - Parameters:
    ///   - fields: The fields to read from.
    ///   - count: How many numbers are needed.
    /// - Returns: The first `count` fields that are numbers.
    /// - Throws: ``ScriptError`` when fewer than `count` of them are numbers.
    private static func numbers(_ fields: ArraySlice<String>, count: Int) throws -> [Float] {
        let values = fields.prefix(count).compactMap { Float($0) }
        guard values.count == count else { throw ScriptError(description: "expected \(count) numbers") }
        return values
    }
}
