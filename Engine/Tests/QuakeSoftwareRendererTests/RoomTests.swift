// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeAssets
import QuakeClient
import QuakeSoftwareRenderer
import QuakeTestSupport
import Testing

/// The pinned images `Reference/capture.c` makes in its room mode, drawn again by the Swift renderer.
@Suite("Generated room")
struct RoomTests {
    @Test("The room fixture matches WinQuake in all 64,000 indices")
    func roomMatchesReference() throws {
        let fixture = try RendererFixture()
        let frame = try #require(try fixture.firstFrame())
        var camera = Camera(origin: SIMD3(-72, -48, 48), angles: SIMD3(10, 18, 0))
        camera.fieldOfView = SIMD2(90, 0)
        let renderer = try SoftwareRenderer(assets: fixture.assets)
        renderer.settings.viewSize = 120
        renderer.settings.drawsEntities = false
        renderer.settings.drawsViewModel = false
        renderer.renderView(try frame.level(seenFrom: camera))

        let expected = try Data(contentsOf: RendererFixture.fixtures.appending(path: "room.idx"))
        #expect(renderer.viewRect == PixelRect(x: 0, y: 0, width: 320, height: 200))
        #expect(renderer.framebuffer.pixels.count == 64_000)
        let differing = zip(renderer.framebuffer.pixels, expected).count { $0 != $1 }
        #expect(differing == 0, "\(differing) of 64,000 indices differ from room.idx")
    }

    @Test("A 256-pixel ramp drawn with Draw_Pic matches ramp.idx and the palette loads as ramp.pal")
    func rampMatchesReference() throws {
        let fixture = try RendererFixture()
        var screen = IndexedFramebuffer(width: 320, height: 200)
        let ramp = IndexedImage(width: 256, height: 1, pixels: (0...255).map { UInt8($0) })
        screen.drawPicture(ramp, x: 0, y: 0)
        let expected = try Data(contentsOf: RendererFixture.fixtures.appending(path: "ramp.idx"))
        #expect(Array(screen.pixels.prefix(256)) == Array(expected))
        let palette = try Data(contentsOf: RendererFixture.fixtures.appending(path: "ramp.pal"))
        #expect(fixture.assets.palette == (try Palette(data: palette)))
    }
}
