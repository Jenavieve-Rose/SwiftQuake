// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeAssets
import QuakeClient
import QuakeHost
import QuakeMetalRenderer
import QuakeTestSupport
import Testing

/// T10.1: every level of id1, *Hipnotic* and *Rogue* loads from its campaign checkpoints and draws in both
/// renderers: each checkpoint the C reference pinned (the start, every secret and rune, the exit and the
/// intermission or finale after it) is shown once through Metal and once through the software renderer.
@Suite(
    "Campaign checkpoints in both renderers", .tags(.retailData),
    .enabled(if: MetalTestSupport.isAvailable, "needs a GPU and Game Files/id1"))
@MainActor
struct CampaignRenderTests {
    nonisolated static let levels = (try? RetailData.campaignCheckpoints()) ?? []

    @Test(
        "T10.1: every checkpoint of every level draws in Metal and software",
        arguments: Self.levels.map {
            "\($0.game)/\($0.map)"
        })
    func everyCheckpointDraws(_ level: String) throws {
        let parts = level.split(separator: "/").map(String.init)
        let (game, map) = (parts[0], parts[1])
        try #require(game == "id1" || RetailData.hasMissionPack(game), "\(game) is not beside id1")
        let directory = try #require(RetailData.directory)
        let assets = try GameAssets(files: GameFileSystem(directory: directory, game: game == "id1" ? nil : game))
        let display = try GameDisplay(assets: assets)
        let target = try OffscreenPresentationTarget(device: display.metal.device, width: 640, height: 480)
        var drawn: [GameDisplay.Backend: Int] = [:]
        var failures: [String] = []
        let table = try ScriptedPlay.campaign(assets: assets, map: map) { step, frame in
            guard let frame else { return failures.append("\(step): no frame") }
            for backend in [GameDisplay.Backend.metal, .software] {
                display.backend = backend
                guard try display.show(frame, on: target) == .rendered else {
                    return failures.append("\(step): \(backend) did not draw")
                }
                display.metal.waitUntilIdle()
                // A drawn view has many colours; a blank or cleared target has one or two.
                if Set(target.pixels()).count < 16 { failures.append("\(step): \(backend) drew a blank frame") }
                drawn[backend, default: 0] += 1
            }
        }
        let rows = table.split(separator: "\n").count - 1
        #expect(failures.isEmpty, "\(failures)")
        #expect(drawn[.metal] == rows && drawn[.software] == rows)
    }
}
