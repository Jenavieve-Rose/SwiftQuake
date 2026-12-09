// SPDX-License-Identifier: GPL-2.0-or-later
// `sw_hudscale`: the software renderer's opt-in whole-number scale for the 2D layer (status bar, menus,
// console, centred text). WinQuake has no such setting; scale 1 must stay pixel for pixel WinQuake.
import QuakeAssets
import QuakeClient
import QuakeHost
import QuakeTestSupport
import Testing

@testable import QuakeSoftwareRenderer

@Suite("Software HUD scale")
struct HUDScaleTests {
    /// A 3 by 2 picture with a transparent texel in the middle of its top row.
    private static let picture = IndexedImage(width: 3, height: 2, pixels: [1, 255, 3, 4, 5, 6])

    /// `screen` blown up `scale` times, nearest pixel.
    private static func upscaled(_ screen: IndexedFramebuffer, by scale: Int) -> [UInt8] {
        var pixels: [UInt8] = []
        for row in 0..<(screen.height * scale) {
            for column in 0..<(screen.width * scale) {
                pixels.append(screen.pixels[(row / scale) * screen.width + column / scale])
            }
        }
        return pixels
    }

    @Test("The scale never leaves less than 320 by 200 of canvas, and is at least 1")
    func scaleIsClamped() {
        var screen = IndexedFramebuffer(width: 640, height: 480)
        screen.overlayScale = 5
        #expect(screen.overlayScale == 2)
        #expect(screen.canvasWidth == 320 && screen.canvasHeight == 240)
        screen.overlayScale = 0
        #expect(screen.overlayScale == 1)
        #expect(screen.canvasWidth == 640)
    }

    @Test("At scale 2 every 2D primitive draws the scale-1 picture blown up, nearest pixel")
    func primitivesScaleUp() {
        var small = IndexedFramebuffer(width: 320, height: 200)
        var large = IndexedFramebuffer(width: 640, height: 400)
        large.overlayScale = 2
        let sheet = (0..<(128 * 128)).map { UInt8(truncatingIfNeeded: $0 % 7) }
        let translation = (0...255).map { UInt8(255 - $0) }
        for index in [0, 1] {
            func draw(_ screen: inout IndexedFramebuffer) {
                screen.fill(x: 10, y: 10, width: 50, height: 20, color: 9)
                screen.drawPicture(Self.picture, x: 300, y: 190)
                screen.drawMaskedPicture(Self.picture, x: 20, y: 15)
                screen.drawTranslatedPicture(Self.picture, x: 40, y: 15, translation: translation)
                screen.drawCharacter(65, x: 100, y: -3, sheet: sheet)
                screen.drawString(Array("Quake".utf8), x: 120, y: 100, sheet: sheet)
                screen.tile(Self.picture, x: 200, y: 50, width: 31, height: 17)
                screen.drawClippedPicture(Self.picture, x: 318, y: -1, masked: true)
            }
            if index == 0 { draw(&small) } else { draw(&large) }
        }
        #expect(large.pixels == Self.upscaled(small, by: 2))
    }

    @Test("Scale 1 leaves the screen exactly as before: fills and tiles clip to the screen as Draw_Fill does")
    func scaleOneIsWinQuake() {
        var screen = IndexedFramebuffer(width: 320, height: 200)
        screen.fill(x: -5, y: 195, width: 10, height: 10, color: 4)
        #expect(screen.pixels[199 * 320 + 4] == 4)
        #expect(screen.pixels[199 * 320 + 5] == 0)
        #expect(screen.pixels[194 * 320] == 0)
    }

    @Test("A screen that is not a whole number of scaled pixels: fills reaching the canvas edge cover the rest")
    func leftoverPixelsAreCovered() {
        // 1024 by 768 at scale 3 is a 341 by 256 canvas, 1023 pixels across: one column left over.
        var screen = IndexedFramebuffer(width: 1024, height: 768)
        screen.overlayScale = 3
        #expect(screen.canvasWidth == 341 && screen.canvasHeight == 256)
        screen.fill(x: 0, y: 0, width: screen.canvasWidth, height: screen.canvasHeight, color: 7)
        #expect(screen.pixels.allSatisfy { $0 == 7 })
        // 1280 by 1024 at scale 3: 341 by 341, the leftover row at the top, the bar flush with the bottom.
        var tall = IndexedFramebuffer(width: 1280, height: 1024)
        tall.overlayScale = 3
        #expect(tall.canvasOrigin.y == 1 && tall.canvasOrigin.x == 1)
        tall.drawPicture(Self.picture, x: 0, y: tall.canvasHeight - 2)
        #expect(tall.pixels[1023 * 1280 + 1] == 4 && tall.pixels[1023 * 1280] == 0)
    }
}

@Suite(
    "Software HUD scale with retail data", .tags(.retailData),
    .enabled(if: RetailData.isAvailable, "needs Game Files/id1"))
struct RetailHUDScaleTests {
    private static func render(_ renderer: SoftwareRenderer, until frameNumber: Int, assets: GameAssets) throws {
        var player = try DemoPlayer(assets: assets, demoNamed: "demo1")
        var clock = HostClock()
        while player.ending == nil {
            _ = clock.advance(by: 1 / 60)
            guard let frame = try player.advance(delta: clock.frameDuration, observer: nil) else { continue }
            renderer.render(frame)
            if frame.number >= frameNumber { return }
        }
    }

    @Test("Scaled, the status bar is WinQuake's bar blown up, and the view stops above it")
    func scaledBarMatchesClassic() throws {
        let assets = try GameAssets(directory: try #require(RetailData.directory))
        let classic = try SoftwareRenderer(assets: assets)
        classic.settings.notifyTime = 0
        try Self.render(classic, until: 128, assets: assets)
        let classicBar = Array(classic.framebuffer.rows(152..<200))
        // 640 by 480 at scale 2 and 1280 by 1024 at auto (4): the bar and inventory, 48 rows, centred.
        for (width, height, setting, scale) in [(640, 480, 2, 2), (1280, 1024, 0, 4), (800, 600, 9, 2)] {
            let renderer = try SoftwareRenderer(assets: assets)
            renderer.settings.notifyTime = 0
            renderer.settings.hudScale = setting
            renderer.screen = ScreenGeometry(width: width, height: height)
            try Self.render(renderer, until: 128, assets: assets)
            let screen = renderer.framebuffer
            #expect(screen.overlayScale == scale)
            let left = screen.canvasOrigin.x + (screen.canvasWidth - 320) / 2 * scale
            var bar: [UInt8] = []
            var expected: [UInt8] = []
            for row in (height - 48 * scale)..<height {
                let sourceRow = (row - (height - 48 * scale)) / scale
                bar += screen.pixels[(row * width + left)..<(row * width + left + 320 * scale)]
                expected += (0..<(320 * scale)).map { classicBar[sourceRow * 320 + $0 / scale] }
            }
            #expect(bar == expected, "\(width)x\(height) status bar")
            #expect(renderer.viewRect.bottom <= height - 48 * scale, "\(width)x\(height)")
        }
    }

    @Test("The default, 1, draws the bar pixel for pixel at a high resolution, as WinQuake does")
    func defaultIsRetail() throws {
        let assets = try GameAssets(directory: try #require(RetailData.directory))
        let renderer = try SoftwareRenderer(assets: assets)
        #expect(renderer.settings.hudScale == 1)
        renderer.screen = ScreenGeometry(width: 1280, height: 1024)
        try Self.render(renderer, until: 16, assets: assets)
        #expect(renderer.framebuffer.overlayScale == 1)
        #expect(renderer.viewRect.bottom <= 1024 - 48 && renderer.viewRect.bottom > 1024 - 48 * 2)
    }
}
