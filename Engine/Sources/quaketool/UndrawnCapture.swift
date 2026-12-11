// SPDX-License-Identifier: GPL-2.0-or-later
// T12.7: large maps through the software renderer leave no pixel undrawn.
import QuakeAssets
import QuakeClient
import QuakeFoundation
import QuakeHost
import QuakeSoftwareRenderer

/// Plays a level's encounter (run forward, fire from the 61st frame) and, every tenth frame, draws the player's
/// view and the level alone from the same point facing the four compass directions, at 320 by 200 and at 1600 by
/// 1200. Each line names the checkpoint, how many pixels of the 3D view no surface covered, and how many faces,
/// brush pieces and spans a full pool dropped. WinQuake's rasterizer leaves the odd one-pixel seam between faces
/// at high resolutions on id1 maps too; a pool refusal is what a capacity limit would add.
struct UndrawnCapture {
    static let modes = [ScreenGeometry.classic, ScreenGeometry(width: 1600, height: 1200)]
    static let checkpointInterval = 10

    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    let map: String
    let profile: EngineProfile?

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
