// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeAssets
import QuakeClient
import QuakeTestSupport
import Testing

@testable import QuakeHost

@Suite("Timedemo count")
struct TimedemoCountTests {
    @Test("CL_FinishTimeDemo's line: frames after the first, seconds and fps as %5.1f")
    func summary() {
        var count = TimedemoCount()
        for frame in 0...4 { count.count(at: 10 + Double(frame) * 0.25) }
        #expect(count.summary == "4 frames   1.0 seconds   4.0 fps\n")
    }

    @Test("A timedemo that never signs on reports no frames over one second")
    func empty() {
        #expect(TimedemoCount().summary == "0 frames   1.0 seconds   0.0 fps\n")
    }
}

@Suite("Demos in the game", .tags(.retailData), .enabled(if: RetailData.isAvailable))
struct GameDemoTests {
    private static func session() throws -> GameSession {
        let assets = try GameAssets(directory: try #require(RetailData.directory))
        var session = try GameSession(assets: assets, transport: nil)
        session.start(scripts: ScriptedPlay.PackScriptsOnly(files: assets.files))
        return session
    }

    @Test("timedemo plays demo1 to its end, one record a frame, and prints the frame rate")
    func timedemo() throws {
        var session = try Self.session()
        session.enqueue("timedemo demo1\n")
        var console = ""
        var framesShown = 0
        _ = session.advance(by: 1.0 / 60)
        #expect(session.isTimedemoPlaying)
        for _ in 0..<3000 where session.isTimedemoPlaying {
            _ = session.advance(by: 1.0 / 60)
            console += session.takeConsoleOutput()
            if session.displayFrame != nil { framesShown += 1 }
        }
        console += session.takeConsoleOutput()
        #expect(!session.isTimedemoPlaying)
        #expect(framesShown > 900)
        let summary = try #require(console.split(separator: "\n").first { $0.contains(" frames ") })
        #expect(summary.hasSuffix(" fps"))
        // quaketool's benchmark draws 970 frames of demo1 (Docs/release/timedemo-m4pro.tsv); CL_FinishTimeDemo
        // leaves out the first, which starts the clock.
        #expect(summary.hasPrefix("969 frames "))
    }

    @Test("playdemo plays at the server's pace and stopdemo ends it")
    func playAndStop() throws {
        var session = try Self.session()
        session.enqueue("playdemo demo1\n")
        for _ in 0..<120 { _ = session.advance(by: 1.0 / 60) }
        #expect(!session.isTimedemoPlaying)
        #expect(session.client.isSignedOn)
        #expect(session.displayFrame != nil)
        session.enqueue("stopdemo\n")
        _ = session.advance(by: 1.0 / 60)
        #expect(!session.client.isSignedOn)
        #expect(session.displayFrame == nil)
    }

    @Test("A missing demo says so and leaves no playback")
    func missing() throws {
        var session = try Self.session()
        session.enqueue("timedemo nosuchdemo\n")
        let printed = (session.advance(by: 1.0 / 60)?.consoleOutput ?? "") + session.takeConsoleOutput()
        #expect(printed.contains("ERROR: couldn't open."))
        #expect(!session.isTimedemoPlaying)
    }
}
