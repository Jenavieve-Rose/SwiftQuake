// SPDX-License-Identifier: GPL-2.0-or-later
// Video modes, checked against vid_win.c (`vid.aspect`), d_surf.c (D_SurfaceCacheForRes), console.c
// (Con_CheckResize), sbar.c and menu.c (the `(vid.width - 320) >> 1` centring) and vkQuake's AdaptFovx.
import CryptoKit
import Foundation
import QuakeAssets
import QuakeClient
import QuakeHost
import QuakeTestSupport
import Testing

@testable import QuakeSoftwareRenderer

@Suite("Video modes")
struct VideoModeTests {
    @Test("Every mode is shown 4:3, so vid.aspect is its height over width times 4/3")
    func pixelAspect() {
        #expect(ScreenGeometry.classic.pixelAspect == Float(Double(Float(200) / Float(320)) * (320.0 / 240.0)))
        #expect(ScreenGeometry(width: 640, height: 480).pixelAspect == 1)
        #expect(ScreenGeometry(width: 320, height: 240).pixelAspect == 1)
        #expect(abs(ScreenGeometry(width: 1280, height: 720).pixelAspect - 0.75) < 1e-6)
    }

    @Test("Hor+: 90 degrees across 4:3 widens to about 106 across 16:9 and stays 90 at 4:3")
    func adaptedFieldOfView() {
        #expect(ScreenGeometry.classic.adaptedFieldOfView(90) == 90)
        let wide = ScreenGeometry(width: 384, height: 216, displayAspect: 16.0 / 9.0)
        #expect(abs(wide.adaptedFieldOfView(90) - 106.26) < 0.01)
    }

    @Test("The surface cache grows by three bytes for every pixel past 320 by 200")
    func surfaceCacheSize() {
        #expect(ScreenGeometry.classic.surfaceCacheBytes == 600 * 1024)
        #expect(ScreenGeometry(width: 640, height: 480).surfaceCacheBytes == 600 * 1024 + (640 * 480 - 64000) * 3)
    }

    @Test("The menu's mode list is WinQuake's three windowed modes and twelve fullscreen modes")
    func modeList() {
        #expect(VideoMode.all.count == 16)
        #expect(VideoMode.all.prefix(3).map(\.name) == ["320x240", "640x480", "800x600"])
        #expect(VideoMode.all[VideoMode.defaultMode].longName == "320x200 fullscreen")
        #expect(VideoMode.all[14].name == "1280x1024")
        #expect(VideoMode.all.last?.longName == "native 4:3 fullscreen")
        #expect(VideoMode.current(modeVariable: -1, defaultVariable: 9) == 9)
        #expect(VideoMode.current(modeVariable: 4, defaultVariable: 9) == 4)
        #expect(VideoMode.current(modeVariable: -1, defaultVariable: 99) == VideoMode.defaultMode)
    }

    @Test("The display-matched mode is 4:3 at the display's height, within the renderer's limits")
    func displayMatchedSize() {
        let largest = ScreenGeometry.maximumHeight
        // A 16:10 MacBook panel at full height, beyond the limit, is held to 2040 by 1530.
        #expect(
            VideoMode.displayMatchedSize(displayWidth: 3456, displayHeight: 2234, largestHeight: largest) == (
                2040, 1530
            ))
        // 1920 by 1080: 1440 by 1080, black bars of 240 at each side.
        #expect(
            VideoMode.displayMatchedSize(displayWidth: 1920, displayHeight: 1080, largestHeight: largest) == (
                1440, 1080
            ))
        // A display narrower than 4:3 is limited by its width instead.
        #expect(
            VideoMode.displayMatchedSize(displayWidth: 1280, displayHeight: 1024, largestHeight: largest) == (1280, 960)
        )
        // Every column of the widest screen fits the edges' 12.20 fixed point.
        #expect(ScreenGeometry.maximumWidth < 2048)
        #expect(TurbulenceTables.maximumDimension >= ScreenGeometry.maximumWidth)
    }

    @Test("Con_CheckResize keeps the newest lines' text that still fits")
    func consoleResize() {
        var console = ConsoleText()
        console.print(Array("first line\n".utf8), time: 1)
        console.print(Array("second line\n".utf8), time: 1)
        console.resize(toScreenWidth: 640)
        #expect(console.lineWidth == 78)
        let last = String(decoding: console.line(console.currentLine), as: UTF8.self)
        #expect(last.hasPrefix("second line"))
        console.resize(toScreenWidth: 320)
        #expect(console.lineWidth == 38)
        #expect(String(decoding: console.line(console.currentLine - 1), as: UTF8.self).hasPrefix("first line"))
    }
}

@Suite(
    "Video modes with retail data", .tags(.retailData),
    .enabled(if: RetailData.isAvailable, "needs Game Files/id1"))
struct RetailVideoModeTests {
    /// Draws demo1 at `screen` until `frameNumber`, then returns that frame's screen.
    private static func render(
        _ renderer: SoftwareRenderer, until frameNumber: Int, switchingAt switchFrame: Int? = nil,
        to screen: ScreenGeometry? = nil, assets: GameAssets
    ) throws -> RenderFrame? {
        var player = try DemoPlayer(assets: assets, demoNamed: "demo1")
        var clock = HostClock()
        while player.ending == nil {
            _ = clock.advance(by: 1 / 60)
            guard let frame = try player.advance(delta: clock.frameDuration, observer: nil) else { continue }
            if let switchFrame, let screen, frame.number == switchFrame { renderer.screen = screen }
            renderer.render(frame)
            if frame.number >= frameNumber { return frame }
        }
        return nil
    }

    @Test("Every fullscreen mode draws demo1 with the status bar centred and the same as at 320 by 200")
    func everyModeDraws() throws {
        let assets = try GameAssets(directory: try #require(RetailData.directory))
        let classic = try SoftwareRenderer(assets: assets)
        classic.settings.notifyTime = 0
        _ = try Self.render(classic, until: 128, assets: assets)
        let classicBar = classic.framebuffer.rows(176..<200)
        for mode in VideoMode.all where mode.isFullScreen && mode.width > 320 {
            let renderer = try SoftwareRenderer(assets: assets)
            renderer.settings.notifyTime = 0
            renderer.screen = ScreenGeometry(width: mode.width, height: mode.height)
            _ = try Self.render(renderer, until: 128, assets: assets)
            let screen = renderer.framebuffer
            #expect(screen.width == mode.width && screen.height == mode.height)
            let left = (mode.width - 320) / 2
            var bar: [UInt8] = []
            for row in (mode.height - 24)..<mode.height {
                bar += screen.pixels[(row * mode.width + left)..<(row * mode.width + left + 320)]
            }
            #expect(bar == Array(classicBar), "\(mode.name) status bar")
        }
    }

    @Test("The display-matched mode's largest screen, 2040 by 1530, draws demo1 with WinQuake's bar centred")
    func largestScreenDraws() throws {
        let assets = try GameAssets(directory: try #require(RetailData.directory))
        let classic = try SoftwareRenderer(assets: assets)
        classic.settings.notifyTime = 0
        _ = try Self.render(classic, until: 128, assets: assets)
        let classicBar = Array(classic.framebuffer.rows(176..<200))
        let renderer = try SoftwareRenderer(assets: assets)
        renderer.settings.notifyTime = 0
        renderer.screen = ScreenGeometry(width: 2040, height: 1530)
        _ = try Self.render(renderer, until: 128, assets: assets)
        let screen = renderer.framebuffer
        #expect(screen.width == 2040 && screen.height == 1530)
        let left = (2040 - 320) / 2
        var bar: [UInt8] = []
        for row in (1530 - 24)..<1530 { bar += screen.pixels[(row * 2040 + left)..<(row * 2040 + left + 320)] }
        #expect(bar == classicBar)
        // The view above the bar is drawn, not left at the clear colour.
        let view = renderer.viewRect
        #expect(view.right <= 2040 && view.bottom <= 1530 - 48)
        #expect(Set(screen.rows(view.y..<view.bottom)).count > 32)
    }

    @Test("Back at 320 by 200 after another mode, the screen matches WinQuake's again")
    func switchingBackMatchesWinQuake() throws {
        let assets = try GameAssets(directory: try #require(RetailData.directory))
        let renderer = try SoftwareRenderer(assets: assets)
        renderer.settings.notifyTime = 0
        renderer.screen = ScreenGeometry(width: 640, height: 480)
        _ = try Self.render(renderer, until: 32, switchingAt: 32, to: .classic, assets: assets)
        let digest = SHA256.hash(data: Data(renderer.framebuffer.pixels)).map { String(format: "%02x", $0) }.joined()
        #expect(digest == RetailCheckpointTests.referenceDigests["demo1"]?[32])
    }

    @Test("crosshair 1 draws WinQuake's '+' with its corner at the view's centre, moved by cl_crossx and cl_crossy")
    func crosshair() throws {
        let assets = try GameAssets(directory: try #require(RetailData.directory))
        var screens: [[UInt8]] = []
        for placement in [nil, CrosshairPlacement(), CrosshairPlacement(x: 20, y: -10)] {
            let renderer = try SoftwareRenderer(assets: assets)
            renderer.settings.notifyTime = 0
            renderer.settings.crosshair = placement
            _ = try Self.render(renderer, until: 128, assets: assets)
            screens.append(renderer.framebuffer.pixels)
            if placement != nil {
                let view = renderer.viewRect
                let changed = screens[0].indices.filter { screens[0][$0] != screens.last?[$0] }
                let left = view.x + view.width / 2 + Int(placement?.x ?? 0)
                let top = view.y + view.height / 2 + Int(placement?.y ?? 0)
                #expect(!changed.isEmpty)
                #expect(
                    changed.allSatisfy { (left..<left + 8).contains($0 % 320) && (top..<top + 8).contains($0 / 320) })
            }
        }
    }
}
