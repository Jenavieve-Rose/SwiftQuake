// SPDX-License-Identifier: GPL-2.0-or-later
// T8.3, T8.4 and the automated half of T8.5: the app's own frame loop, driven through its menus with key presses.
import Foundation
import QuakeAssets
import QuakeClient
import QuakeCommands
import QuakeHost
import QuakeMetalRenderer
import QuakeServer
import QuakeSoftwareRenderer
import QuakeTestSupport
import QuartzCore
import Testing

@testable import SwiftQuake

@Suite("Game loop", .tags(.retailData), .enabled(if: RetailData.isAvailable), .serialized)
@MainActor
struct GameLoopTests {
    /// A controller drawing into a window-sized layer, ticking at 60 frames a second.
    @MainActor
    final class Harness {
        let controller: GameController
        let target: LayerPresentationTarget
        private var time: CFTimeInterval = 1000
        var didQuit = false

        init(renderer: GameDisplay.Backend, support: URL, game: String = "id1") throws {
            let folder = try #require(RetailData.directory)
            let choice = LaunchChoice(folder: folder, game: game, renderer: renderer.rawValue, startsFullScreen: false)
            controller = try GameController(choice: choice, supportDirectory: support)
            let layer = CAMetalLayer()
            layer.device = controller.display.metal.device
            layer.bounds = CGRect(x: 0, y: 0, width: 960, height: 600)
            layer.contentsScale = 1
            target = LayerPresentationTarget(layer: layer)
            controller.onQuit = { [unowned self] in self.didQuit = true }
        }

        func run(frames: Int) {
            for _ in 0..<frames {
                time += 1.0 / 60
                controller.tick(timestamp: time, target: target, isFullScreen: false)
            }
        }

        /// Runs until `condition` holds, at most `limit` frames.
        func run(until condition: () -> Bool, limit: Int = 1200) -> Bool {
            for _ in 0..<limit {
                if condition() { return true }
                run(frames: 1)
            }
            return condition()
        }

        func press(_ keys: Key...) {
            for key in keys {
                controller.enqueue(.key(KeyEvent(key: key, isPressed: true)))
                controller.enqueue(.key(KeyEvent(key: key, isPressed: false)))
                run(frames: 2)
            }
        }

        func type(_ text: String) {
            for byte in text.utf8 { press(Key(number: byte)) }
        }

        var level: String? { controller.session.server?.levelName }
        var isPlaying: Bool { controller.session.client.isSignedOn && controller.session.displayFrame != nil }
    }

    private static func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "SwiftQuakeTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test("New game, save, quit, relaunch, load, change map (T8.3, T8.5)", arguments: GameDisplay.Backend.allCases)
    func fullLoop(renderer: GameDisplay.Backend) throws {
        let support = try Self.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: support) }

        // The game opens on the main menu: Single Player, New Game.
        let first = try Harness(renderer: renderer, support: support)
        first.run(frames: 10)
        #expect(first.controller.keyDestination == .menu)
        first.press(.enter, .enter)
        #expect(first.run { first.isPlaying })
        #expect(first.level == "start")
        #expect(first.controller.keyDestination == .game)
        first.run(frames: 120)
        if renderer == .metal {
            // Metal draws the view at the window's resolution: the 4:3 image in a 960 by 600 layer is 800 by 600.
            first.controller.display.metal.keepsTargets = true
            first.run(frames: 1)
            let drawn = try first.controller.display.metal.readTargets()
            #expect(drawn.width == 800 && drawn.height == 600)
        }

        // Escape, Single Player, down twice to Save, the first slot.
        first.press(.escape, .enter, .downArrow, .downArrow, .enter, .enter)
        first.run(frames: 5)
        #expect(FileManager.default.fileExists(atPath: try #require(Self.saveFile(in: support)).path))

        // Escape, up to Quit, yes.
        first.press(.escape, .upArrow, .enter, Key(number: UInt8(ascii: "y")))
        first.run(frames: 2)
        #expect(first.didQuit)
        #expect(Self.configFile(in: support) != nil)

        // Relaunch: Single Player, Load, the first slot.
        let second = try Harness(renderer: renderer, support: support)
        second.run(frames: 10)
        second.press(.enter, .downArrow, .enter, .enter)
        #expect(second.run { second.isPlaying })
        #expect(second.level == "start")

        // The console changes the map.
        second.press(Key(number: UInt8(ascii: "`")))
        #expect(second.controller.keyDestination == .console)
        second.type("changelevel e1m1")
        second.press(.enter, Key(number: UInt8(ascii: "`")))
        #expect(second.run { second.level == "e1m1" && second.isPlaying })
        #expect(second.controller.keyDestination == .game)
    }

    @Test(
        "Metal full screen keeps 4:3 at the display's own pixels",
        arguments: [(2560.0, 1440.0, 1.0, 1920, 1440), (1512.0, 982.0, 2.0, 2619, 1964)])
    func metalFullScreen(points: (Double, Double, Double, Int, Int)) throws {
        let (width, height, scale, imageWidth, imageHeight) = points
        let support = try Self.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: support) }
        let harness = try Harness(renderer: .metal, support: support)
        harness.run(frames: 10)
        harness.press(.enter, .enter)
        #expect(harness.run { harness.isPlaying })
        // A full-screen window covers the display; the layer's pixels are its points times the backing scale.
        harness.target.layer.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        harness.target.layer.contentsScale = scale
        harness.controller.display.metal.keepsTargets = true
        harness.run(frames: 5)
        let layout = harness.target.layout
        #expect(layout.drawableWidth == Int(width * scale) && layout.drawableHeight == Int(height * scale))
        #expect(layout.imageRect.width == imageWidth && layout.imageRect.height == imageHeight)
        let drawn = try harness.controller.display.metal.readTargets()
        #expect(drawn.width == imageWidth && drawn.height == imageHeight)
    }

    @Test("A key held as focus is lost is released, and stays released on return (T8.4)")
    func refocusReleasesKeys() throws {
        let support = try Self.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: support) }
        let harness = try Harness(renderer: .software, support: support)
        harness.run(frames: 10)
        harness.press(.enter, .enter)
        #expect(harness.run { harness.isPlaying })
        let bindings = harness.controller.session.host.interpreter.bindings
        let forward = try #require((0...255).map { Key(number: UInt8($0)) }.first { bindings[$0] == "+forward" })
        harness.controller.enqueue(.key(KeyEvent(key: forward, isPressed: true)))
        harness.run(frames: 2)
        #expect(harness.controller.session.host.buttons[.forward].isHeld)
        harness.controller.loseFocus()
        harness.run(frames: 2)
        #expect(!harness.controller.session.host.buttons[.forward].isHeld)
        harness.controller.regainFocus()
        harness.run(frames: 10)
        #expect(!harness.controller.session.host.buttons[.forward].isHeld)
        // The key works again once pressed anew.
        harness.controller.enqueue(.key(KeyEvent(key: forward, isPressed: true)))
        harness.run(frames: 2)
        #expect(harness.controller.session.host.buttons[.forward].isHeld)
    }

    @Test("Each mission pack starts a new game from the menu", arguments: ["hipnotic", "rogue"])
    func missionPacks(game: String) throws {
        let folder = try #require(RetailData.directory)
        try #require(GameFileSystem.games(in: folder).contains(game))
        let support = try Self.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: support) }
        let harness = try Harness(renderer: .software, support: support, game: game)
        harness.run(frames: 10)
        harness.press(.enter, .enter)
        #expect(harness.run { harness.isPlaying })
        #expect(harness.level == "start")
        harness.run(frames: 300)
        #expect(harness.controller.session.lastError == nil)
        #expect(harness.isPlaying)
    }

    private static func saveFile(in support: URL) -> URL? {
        FileManager.default.enumerator(at: support, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.first { $0.lastPathComponent == "s0.sav" }
    }

    private static func configFile(in support: URL) -> URL? {
        FileManager.default.enumerator(at: support, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.first { $0.lastPathComponent == "config.cfg" }
    }
}
