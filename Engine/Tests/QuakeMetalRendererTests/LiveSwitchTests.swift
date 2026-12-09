// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Metal
import QuakeAssets
import QuakeClient
import QuakeHost
import QuakeMetalRenderer
import QuakeSoftwareRenderer
import QuakeTestSupport
import Testing

/// T7.6, the phase's exit gate: a live game of `e1m1` shown through both renderers in turn, paused and
/// resumed, with a GPU capture of the frames written for Xcode to replay.
@Suite(
    "Live renderer switch", .tags(.retailData),
    .enabled(if: MetalTestSupport.isAvailable, "needs a GPU and Game Files/id1"))
@MainActor
struct LiveSwitchTests {
    /// Where the capture is left for opening in Xcode.
    static let captureURL = FileManager.default.temporaryDirectory.appending(path: "SwiftQuake-T7.6.gputrace")

    /// A live game and the display showing it.
    @MainActor
    final class LiveGame {
        var session: GameSession
        let display: GameDisplay
        let target: OffscreenPresentationTarget
        var shown: [GameDisplay.Backend: Int] = [:]

        init() throws {
            let assets = try MetalTestSupport.assets()
            session = try ScriptedPlay.retailSession(assets: assets)
            display = try GameDisplay(assets: assets)
            target = try OffscreenPresentationTarget(device: display.metal.device, width: 640, height: 480)
        }

        /// Runs one 60th of a second of game time and shows the latest frame.
        @discardableResult
        func step() throws -> RenderFrame? {
            _ = session.advance(by: 1 / 60)
            guard let frame = session.latestRenderFrame else { return nil }
            if try display.show(frame, on: target) == .rendered { shown[display.backend, default: 0] += 1 }
            return frame
        }

        /// Steps until `condition` holds of a frame, at most `limit` times.
        func step(until condition: (RenderFrame) -> Bool, limit: Int) throws -> Bool {
            for _ in 0..<limit {
                if let frame = try step(), condition(frame) { return true }
            }
            return false
        }

        /// Steps `count` times, switching backend every `interval` steps.
        func alternate(_ count: Int, interval: Int) throws {
            for tick in 0..<count {
                if tick % interval == 0 { display.backend = display.backend == .metal ? .software : .metal }
                try step()
            }
        }
    }

    @Test("T7.6: switch renderers during live e1m1, pause, resume, and capture a replayable frame")
    func liveSwitch() throws {
        let game = try LiveGame()
        #expect(try game.step(until: { _ in game.session.client.isSignedOn }, limit: 1200), "signed on to e1m1")
        try game.alternate(120, interval: 10)
        game.session.enqueue("pause\n")
        #expect(try game.step(until: { $0.hud.isPaused }, limit: 120), "the game pauses")
        try game.alternate(40, interval: 5)
        game.display.metal.waitUntilIdle()
        let pausedTime = game.session.latestRenderFrame?.hud.time
        try game.alternate(10, interval: 5)
        #expect(game.session.latestRenderFrame?.hud.time == pausedTime, "time stands still while paused")
        game.session.enqueue("pause\n")
        #expect(try game.step(until: { !$0.hud.isPaused }, limit: 120), "the game resumes")
        try game.alternate(60, interval: 7)
        #expect((game.shown[.metal] ?? 0) > 50)
        #expect((game.shown[.software] ?? 0) > 50)
        try Self.capture(game)
    }

    // A few frames of each backend recorded into a `.gputrace` document.
    private static func capture(_ game: LiveGame) throws {
        guard GPUFrameCapture.isSupported else {
            Issue.record("GPU capture needs MTL_CAPTURE_ENABLED=1 in the test environment")
            return
        }
        try? FileManager.default.removeItem(at: captureURL)
        game.display.metal.waitUntilIdle()
        try GPUFrameCapture.capture(queue: game.display.metal.queue, to: captureURL) {
            game.display.backend = .metal
            try game.step()
            try game.step()
            game.display.backend = .software
            try game.step()
            game.display.metal.waitUntilIdle()
        }
        var isFolder: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: captureURL.path(), isDirectory: &isFolder))
        let contents = (try? FileManager.default.subpathsOfDirectory(atPath: captureURL.path())) ?? []
        #expect(!contents.isEmpty, "the capture holds the recorded frames")
    }
}
