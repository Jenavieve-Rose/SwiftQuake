// SPDX-License-Identifier: GPL-2.0-or-later
// Writes the same images as the C reference's `software` capture mode (Reference/capture.c: Ref_RasterStage
// and the demo checkpoint images), so Reference/verify_software.py can compare the two renderers.
import Foundation
import QuakeAssets
import QuakeClient
import QuakeHost
import QuakeSoftwareRenderer

/// Plays a demo at 60 host frames a second through the software renderer, saving every stage of the 3D view
/// and the finished screen at the checkpoint frames.
///
/// `quaketool render` makes one of these from its parsed options (see ``ToolCommand``) and calls ``run(assets:)``.
/// The checkpoint frames are client frame numbers, as in ``ReplayCapture``. At each one the capture writes:
///
/// - `frame-NNNNNN.<stage>.idx`: the 3D view's palette indices after each ``RenderStage``, row by row.
/// - `frame-NNNNNN.z16`: the depth buffer as little-endian 16-bit values, written with the particle stage.
/// - `demo-NNN.idx` and `demo-NNN.pal`: the finished screen's indices and the frame's palette.
///
/// ```swift
/// let options = ReplayCapture.Options(
///     demo: "demo1", isTimedemo: false, checkpoints: [32, 128], output: URL(filePath: "out"))
/// let summary = try RenderCapture(options: options).run(assets: assets)
/// ```
struct RenderCapture {
    /// The demo, checkpoint frames, output folder and optional screen size to render with.
    let options: ReplayCapture.Options

    /// Plays the demo to its end through the software renderer and returns a one-line summary.
    ///
    /// Each host frame advances the clock by 1/60 of a second, as the C reference does. Frames the player
    /// doesn't produce (it returns `nil` while it waits for more demo) are skipped. The output folder is
    /// created if it doesn't exist.
    ///
    /// - Parameter assets: The game's files, which the demo player and the renderer both read.
    /// - Returns: The demo's name and how many host frames the client ran, ending in a newline.
    /// - Throws: ``ReplayCapture/MissingCheckpoints`` when playback ends before every checkpoint frame was
    ///   rendered, or any error from reading the demo, making the renderer or writing a file.
    func run(assets: GameAssets) throws -> String {
        try FileManager.default.createDirectory(at: options.output, withIntermediateDirectories: true)
        var player = try DemoPlayer(assets: assets, demoNamed: options.demo, isTimedemo: options.isTimedemo)
        let renderer = try SoftwareRenderer(assets: assets)
        renderer.settings.notifyTime = 0
        if let size = options.screenSize { renderer.screen = ScreenGeometry(width: size.width, height: size.height) }
        var clock = HostClock()
        var saved: Set<Int> = []
        while player.ending == nil {
            _ = clock.advance(by: 1 / 60, isTimedemo: options.isTimedemo)
            guard let frame = try player.advance(delta: clock.frameDuration, observer: nil) else { continue }
            let isCheckpoint = options.checkpoints.contains(frame.number)
            renderer.stageObserver = isCheckpoint ? stageWriter(frame: frame.number, renderer: renderer) : nil
            renderer.render(frame)
            guard isCheckpoint else { continue }
            let stem = String(format: "demo-%03d", frame.number)
            try Data(renderer.framebuffer.pixels).write(to: options.output.appending(path: stem + ".idx"))
            try Data(frame.palette).write(to: options.output.appending(path: stem + ".pal"))
            saved.insert(frame.number)
        }
        guard saved == options.checkpoints else {
            throw ReplayCapture.MissingCheckpoints(frames: options.checkpoints.subtracting(saved).sorted())
        }
        return "\(options.demo): rendered \(player.client.frameNumber) host frames\n"
    }

    /// Returns the renderer's stage observer, which saves each stage's image for one checkpoint frame.
    ///
    /// Each stage writes the view's rows; the particle stage also writes the depth buffer, as C does. Write
    /// errors are ignored, so a missing file shows up as a failed comparison in the verify script.
    ///
    /// - Parameters:
    ///   - frame: The client frame number used in the file names.
    ///   - renderer: The renderer being observed, held unowned, whose view rectangle sets how many rows are
    ///     saved.
    /// - Returns: A closure for `stageObserver`, called with each stage and the framebuffer it drew into.
    private func stageWriter(frame: Int, renderer: SoftwareRenderer) -> (RenderStage, IndexedFramebuffer) -> Void {
        let output = options.output
        return { [unowned renderer] stage, framebuffer in
            let name = String(format: "frame-%06d.", frame) + stage.rawValue + ".idx"
            let rows = framebuffer.rows(0..<renderer.viewRect.height)
            try? Data(rows).write(to: output.appending(path: name))
            guard stage == .particles else { return }
            let depth = framebuffer.depth.flatMap { value in
                [UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8)]
            }
            try? Data(depth).write(to: output.appending(path: String(format: "frame-%06d.z16", frame)))
        }
    }
}
