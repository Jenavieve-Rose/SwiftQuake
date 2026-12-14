// SPDX-License-Identifier: GPL-2.0-or-later
// Writes the same observations as the C reference's `replay` capture mode (Reference/capture.c), so
// Reference/verify_replay.py can compare the two engines.
import Foundation
import QuakeAssets
import QuakeClient
import QuakeHost

/// Plays a demo headlessly at 60 host frames a second, logging every record and message and saving client
/// checkpoints at chosen frames.
///
/// `quaketool replay` makes one from its parsed options and calls ``run(assets:)``. The output folder gets
/// `opcodes.txt`, a trace of every demo record (`P <number> <frame> <size>`) and every message in it (start
/// byte, end byte, command byte), and one `frame-NNNNNN.json` (a ``ReplayCheckpoint``) for each checkpoint
/// frame. `Reference/verify_replay.py` compares those with the C reference's output. ``RenderCapture``
/// reuses ``Options`` and ``MissingCheckpoints``.
///
/// ```swift
/// let options = ReplayCapture.Options(
///     demo: "demo1", isTimedemo: false, checkpoints: [32, 128, 256], output: URL(filePath: "out"))
/// let summary = try ReplayCapture(options: options).run(assets: assets)
/// ```
struct ReplayCapture {
    /// What a capture plays and where it writes.
    ///
    /// `ToolCommand` builds one from the `--demo`, `--frames`, `--out`, `--timedemo` and `--size` options and
    /// hands it to ``ReplayCapture`` or ``RenderCapture``. Only the render capture reads ``screenSize``.
    ///
    /// ```swift
    /// let options = ReplayCapture.Options(
    ///     demo: "demo1", isTimedemo: true, checkpoints: [32], output: URL(filePath: "out"))
    /// ```
    struct Options {
        /// The name of the demo to play, as `DemoPlayer` looks it up in the game's files.
        var demo: String

        /// A Boolean value that indicates whether the demo plays as a timedemo, which `HostClock` and
        /// `DemoPlayer` treat differently.
        var isTimedemo: Bool

        /// The client frame numbers at which to save a checkpoint.
        var checkpoints: Set<Int>

        /// The folder the capture writes into; it is created if it doesn't exist.
        var output: URL

        /// `--size 640x480`: the software screen to render at (`render` only), else WinQuake's 320 by 200.
        var screenSize: (width: Int, height: Int)? = nil
    }

    /// The error thrown when a demo ends before every requested checkpoint frame was reached.
    ///
    /// Both captures throw it after playback, once they know which frames they saved, so the files for the
    /// frames that were reached are still written. `quaketool` prints its description and exits with 1.
    ///
    /// ```swift
    /// throw ReplayCapture.MissingCheckpoints(frames: [256])
    /// ```
    struct MissingCheckpoints: Error, CustomStringConvertible {
        /// The checkpoint frame numbers that were never reached, in ascending order.
        let frames: [Int]

        var description: String { "playback ended before frames \(frames)" }
    }

    /// The demo, checkpoint frames and output folder to capture with.
    let options: Options

    /// Plays the demo to its end and returns a one-line summary.
    ///
    /// Each host frame advances the clock by 1/60 of a second. The trace is written after playback ends,
    /// even if a checkpoint was missed.
    ///
    /// - Parameter assets: The game's files, from which the demo is read.
    /// - Returns: The demo's name, how many records it held, how many host frames the client ran and what
    ///   ended playback, followed by a newline.
    /// - Throws: ``MissingCheckpoints`` when playback ends before every checkpoint frame, or any error from
    ///   reading the demo or writing a file.
    func run(assets: GameAssets) throws -> String {
        try FileManager.default.createDirectory(at: options.output, withIntermediateDirectories: true)
        var player = try DemoPlayer(assets: assets, demoNamed: options.demo, isTimedemo: options.isTimedemo)
        let trace = TraceLog()
        let observer = DemoPlayer.Observer(
            record: { record, frame in trace.append("P \(record.number) \(frame) \(record.datagram.count)\n") },
            message: { start, end, command in trace.append("\(start) \(end) \(command)\n") })
        var clock = HostClock()
        var saved: Set<Int> = []
        while player.ending == nil {
            _ = clock.advance(by: 1 / 60, isTimedemo: options.isTimedemo)
            guard let frame = try player.advance(delta: clock.frameDuration, observer: observer) else { continue }
            guard options.checkpoints.contains(frame.number) else { continue }
            let checkpoint = ReplayCheckpoint(frame: frame, client: player.client)
            try checkpoint.encoded().write(
                to: options.output.appending(path: String(format: "frame-%06d.json", frame.number)))
            saved.insert(frame.number)
        }
        try Data(trace.text.utf8).write(to: options.output.appending(path: "opcodes.txt"))
        guard saved == options.checkpoints else {
            throw MissingCheckpoints(frames: options.checkpoints.subtracting(saved).sorted())
        }
        return "\(options.demo): \(player.recording.recordsRead) records, \(player.client.frameNumber) host frames, "
            + "ended by \(player.ending.map { "\($0)" } ?? "nothing")\n"
    }
}

/// Collects trace lines from the player's observer callbacks.
///
/// The two closures of the observer capture one log, so it is a class: each callback adds a line that
/// already ends in a newline, and ``ReplayCapture/run(assets:)`` writes `text` out as `opcodes.txt`.
///
/// ```swift
/// let trace = TraceLog()
/// trace.append("P 1 0 24\n")
/// ```
private final class TraceLog {
    /// Every line appended so far, in order.
    private(set) var text = ""

    /// Adds a line to the end of the log.
    ///
    /// - Parameter line: The text to add, including its newline.
    func append(_ line: String) { text += line }
}
