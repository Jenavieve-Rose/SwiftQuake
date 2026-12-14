// SPDX-License-Identifier: GPL-2.0-or-later
// T12.7: large maps through the software renderer leave no pixel undrawn.
import QuakeAssets
import QuakeClient
import QuakeFoundation
import QuakeHost
import QuakeSoftwareRenderer

/// Plays a level's encounter (run forward, fire from the 61st frame) and, every tenth frame, draws the
/// player's view and the level alone from the same point facing the four compass directions, at 320 by 200
/// and at 1600 by 1200.
///
/// Each line names the checkpoint, how many pixels of the 3D view no surface covered, and how many faces,
/// brush pieces and spans a full pool dropped. WinQuake's rasterizer leaves the odd one-pixel seam between
/// faces at high resolutions on id1 maps too; a pool refusal is what a capacity limit would add.
///
/// `ToolCommand` makes one for the `undrawn` command. ``run(assets:)`` plays the level and returns the report,
/// and the caller prints it. At the end of the report one `pools` line for each renderer gives the sizes of
/// its edge, surface and brush-edge pools.
///
/// ```swift
/// let capture = UndrawnCapture(map: "e1m1", profile: nil)
/// let report = try capture.run(assets: assets)
/// ```
struct UndrawnCapture {
    /// The screen sizes each view is drawn at: WinQuake's classic 320 by 200 and 1600 by 1200.
    static let modes = [ScreenGeometry.classic, ScreenGeometry(width: 1600, height: 1200)]

    /// How many played frames pass between checkpoints.
    static let checkpointInterval = 10

    /// The error thrown when the scripted play can't finish.
    ///
    /// The command line prints its ``description`` and exits with a failure.
    struct Failure: Error, CustomStringConvertible {
        /// The reason, as the session reported it or as ``run(assets:)`` words it.
        let description: String
    }

    /// The map to play, such as `e1m1`.
    let map: String

    /// The engine profile to play under, or `nil` for the default.
    let profile: EngineProfile?

    /// Plays the map and returns the capture's report.
    ///
    /// The report has one line for each checkpoint, view and screen size, and a closing `pools` line for each
    /// renderer.
    ///
    /// - Parameter assets: The game's assets.
    /// - Returns: The report, one tab-separated line at a time.
    /// - Throws: ``Failure`` when the session reports an error or doesn't sign on in time, or an error from
    ///   starting the session or drawing a frame.
    func run(assets: GameAssets) throws -> String {
        var session = try ScriptedPlay.retailSession(assets: assets, map: map, profile: profile)
        // The player's view and the level-alone views each keep their own renderers: a renderer files the static
        // entities of the frames it is given, so it must not be handed frames with and without them in turn.
        let renderers = try ["view", "level"].flatMap { kind in
            try Self.modes.map { mode in
                let renderer = try SoftwareRenderer(assets: assets)
                renderer.screen = mode
                return (kind, renderer)
            }
        }
        var report = ""
        var played = 0
        for _ in 0..<600 where played < 120 {
            if session.client.isSignedOn {
                if played == 0 { session.enqueue("+forward\n") }
                if played == 61 { session.enqueue("+attack\n") }
                if played % Self.checkpointInterval == 0, let frame = session.latestRenderFrame {
                    report += try checkpoint(frame, number: played, renderers: renderers)
                }
                played += 1
            }
            session.advance(by: ScriptedPlay.frameDuration)
            if let error = session.lastError { throw Failure(description: error) }
        }
        guard played == 120 else { throw Failure(description: "Local encounter signon failed") }
        for (kind, renderer) in renderers {
            let sizes = renderer.poolSizes
            report += "\(map)\tpools\t\(kind)\t\(renderer.screen.width)x\(renderer.screen.height)"
            report += "\t\(sizes[0])\t\(sizes[1])\t\(sizes[2])\n"
        }
        return report
    }

    /// Draws a checkpoint's views in every renderer and returns their lines of the report.
    ///
    /// The player's view goes to the `view` renderers. The level alone seen from the player's position facing
    /// each compass direction goes to the `level` renderers. At the first checkpoint a control view from far
    /// above the level is added, which must report every pixel as undrawn.
    ///
    /// - Parameters:
    ///   - frame: The render frame to draw.
    ///   - number: The count of played frames at this checkpoint.
    ///   - renderers: Each renderer with the kind of view it draws, `view` or `level`.
    /// - Returns: One line for each view and screen size: the map, `number`, the view's name, the size, the
    ///   undrawn pixel count and the pool refusal count.
    /// - Throws: An error from building a level-only frame.
    private func checkpoint(
        _ frame: RenderFrame, number: Int, renderers: [(String, SoftwareRenderer)]
    ) throws -> String {
        var views = [("view", frame)]
        for yaw in [0, 90, 180, 270] {
            var camera = frame.camera
            camera.angles = SIMD3(0, Float(yaw), 0)
            views.append(("yaw\(yaw)", try frame.level(seenFrom: camera)))
        }
        if number == 0 {
            // The control: from far outside the level every pixel is background, so the count must be the view.
            var camera = frame.camera
            camera.origin += SIMD3(0, 0, 1_000_000)
            views.append(("outside", try frame.level(seenFrom: camera)))
        }
        var lines = ""
        for (kind, renderer) in renderers {
            for (name, view) in views where (name == "view") == (kind == "view") {
                renderer.render(view)
                let mode = "\(renderer.screen.width)x\(renderer.screen.height)"
                lines += "\(map)\t\(number)\t\(name)\t\(mode)\t"
                lines += "\(renderer.undrawnPixelCount)\t\(renderer.poolRefusalCount)\n"
            }
        }
        return lines
    }
}
