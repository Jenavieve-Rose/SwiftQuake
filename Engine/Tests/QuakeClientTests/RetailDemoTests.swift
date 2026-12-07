// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeAssets
import QuakeClient
import QuakeHost
import QuakeTestSupport
import Testing

@Suite("Retail demos", .tags(.retailData), .enabled(if: RetailData.isAvailable, "needs Game Files/id1"))
struct RetailDemoTests {
    struct Expectation: Sendable, CustomTestStringConvertible {
        let demo: String
        let map: String
        let records: Int
        let hostFrames: Int
        let timedemoFrames: Int

        var testDescription: String { demo }
    }

    /// Counts match WinQuake's own replay of the same files (`Reference/verify_replay.py`).
    static let expectations = [
        Expectation(demo: "demo1", map: "maps/e1m3.bsp", records: 975, hostFrames: 4458, timedemoFrames: 971),
        Expectation(demo: "demo2", map: "maps/e1m4.bsp", records: 991, hostFrames: 4196, timedemoFrames: 987),
        Expectation(demo: "demo3", map: "maps/e1m6.bsp", records: 1096, hostFrames: 4940, timedemoFrames: 1092),
    ]

    private let assets: GameAssets

    init() throws {
        assets = try GameAssets(directory: try #require(RetailData.directory))
    }

    @Test("Each demo plays to its disconnect at normal pace and in timedemo", arguments: expectations)
    func playsThrough(expected: Expectation) throws {
        for isTimedemo in [false, true] {
            var player = try DemoPlayer(assets: assets, demoNamed: expected.demo, isTimedemo: isTimedemo)
            var clock = HostClock()
            var snapshots = 0
            var maps: Set<String> = []
            while player.ending == nil {
                _ = clock.advance(by: 1 / 60, isTimedemo: isTimedemo)
                guard let frame = try player.advance(delta: clock.frameDuration) else { continue }
                snapshots += 1
                maps.insert(frame.world.modelNames[1])
            }
            #expect(player.ending == .disconnected)
            #expect(player.recording.recordsRead == expected.records)
            #expect(maps == [expected.map])
            // The frame that reads the disconnect produces no snapshot.
            let hostFrames = isTimedemo ? expected.timedemoFrames : expected.hostFrames
            #expect(player.client.frameNumber == hostFrames)
            #expect(snapshots == hostFrames - 1)
        }
    }
}
