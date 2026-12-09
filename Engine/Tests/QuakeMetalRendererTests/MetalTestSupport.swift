// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Metal
import QuakeAssets
import QuakeClient
import QuakeHost
import QuakeMetalRenderer
import QuakeSoftwareRenderer
import QuakeTestSupport

/// What the Metal tests need: a GPU, and the retail data the renderer's pictures and colormap come from.
enum MetalTestSupport {
    static var isAvailable: Bool { RetailData.isAvailable && MTLCreateSystemDefaultDevice() != nil }

    static func assets() throws -> GameAssets {
        guard let directory = RetailData.directory else { throw MetalRendererError.unavailable("retail data") }
        return try GameAssets(directory: directory)
    }

    /// A palette as 768 bytes of RGB, as `RenderFrame.palette` holds it.
    static func paletteBytes(_ palette: Palette) -> [UInt8] {
        (0..<256).flatMap { [palette.colors[$0].x, palette.colors[$0].y, palette.colors[$0].z] }
    }

    /// Plays a retail demo at 60 frames a second, handing each frame to `body` until it returns false.
    static func playDemo(_ name: String, assets: GameAssets, _ body: (RenderFrame) throws -> Bool) throws {
        var player = try DemoPlayer(assets: assets, demoNamed: name)
        var clock = HostClock()
        while player.ending == nil {
            _ = clock.advance(by: 1 / 60)
            guard let frame = try player.advance(delta: clock.frameDuration, observer: nil) else { continue }
            if try !body(frame) { return }
        }
    }
}

/// A software screen captured at a renderer stage.
final class StageRecorder {
    var screens: [RenderStage: IndexedFramebuffer] = [:]

    func attach(to renderer: SoftwareRenderer) {
        renderer.stageObserver = { [weak self] stage, framebuffer in self?.screens[stage] = framebuffer }
    }
}
