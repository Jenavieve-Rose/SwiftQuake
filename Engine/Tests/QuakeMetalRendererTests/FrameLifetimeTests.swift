// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Metal
import QuakeAssets
import QuakeClient
import QuakeSoftwareRenderer
import QuakeTestSupport
import Testing

@testable import QuakeMetalRenderer

/// A7.2 and A7.3: a level's GPU memory goes when the next level arrives, and drawing never waits on the GPU.
@Suite(
    "Metal frame lifetimes", .tags(.retailData),
    .enabled(if: MetalTestSupport.isAvailable, "needs a GPU and Game Files/id1"))
@MainActor
struct FrameLifetimeTests {
    /// The first frame of a demo, which carries that demo's level.
    static func firstFrame(of demo: String, assets: GameAssets) throws -> RenderFrame? {
        var first: RenderFrame?
        try MetalTestSupport.playDemo(demo, assets: assets) { frame in
            first = frame
            return false
        }
        return first
    }

    @Test("A7.2: GPU resources are released on map change")
    func releasedOnMapChange() throws {
        let assets = try MetalTestSupport.assets()
        let first = try #require(try Self.firstFrame(of: "demo1", assets: assets))
        let second = try #require(try Self.firstFrame(of: "demo2", assets: assets))
        #expect(first.world.identity != second.world.identity)
        let renderer = try MetalRenderer(assets: assets)
        let target = try OffscreenPresentationTarget(device: renderer.device, width: 320, height: 240)
        weak var oldLevel: LevelResources?
        weak var oldVertices: (any MTLBuffer)?
        autoreleasepool {
            _ = try? renderer.render(first, to: target)
            oldLevel = renderer.level
            oldVertices = renderer.level?.world.vertices
        }
        renderer.waitUntilIdle()
        let firstBytes = renderer.levelByteCount
        #expect(firstBytes > 0)
        #expect(oldLevel != nil)
        autoreleasepool { _ = try? renderer.render(second, to: target) }
        renderer.waitUntilIdle()
        #expect(oldLevel == nil, "the old level's resources are released")
        #expect(oldVertices == nil, "the old level's vertex buffer is released")
        #expect(renderer.level?.identity == second.world.identity)
        renderer.releaseLevel()
        #expect(renderer.levelByteCount == 0)
    }

    @Test("A7.3: drawing never waits on the GPU; a frame with no free slot is dropped")
    func noWaitInNormalFrames() throws {
        let assets = try MetalTestSupport.assets()
        let frame = try #require(try Self.firstFrame(of: "demo1", assets: assets))
        let renderer = try MetalRenderer(assets: assets)
        renderer.resolution = .native
        let target = try OffscreenPresentationTarget(device: renderer.device, width: 1600, height: 1200)
        var outcomes: [FrameOutcome] = []
        var mostInFlight = 0
        for _ in 0..<40 {
            outcomes.append(try renderer.render(frame, to: target))
            mostInFlight = max(mostInFlight, renderer.framesInFlight)
        }
        renderer.waitUntilIdle()
        #expect(outcomes.allSatisfy { $0 == .rendered || $0 == .skippedBusy })
        #expect(outcomes.contains(.rendered))
        #expect(mostInFlight <= FrameSlots.count)
        let source = try Self.renderPathSource()
        #expect(!source.contains("waitUntilCompleted"), "the frame path never blocks on a command buffer")
        #expect(!source.contains("waitUntilScheduled"))
    }

    @Test("Resizing and switching resolution rebuild the targets to the new size")
    func resize() throws {
        let assets = try MetalTestSupport.assets()
        let frame = try #require(try Self.firstFrame(of: "demo1", assets: assets))
        let renderer = try MetalRenderer(assets: assets)
        renderer.keepsTargets = true
        let sizes: [(RenderResolution, Int, Int, Int, Int)] = [
            (.classic, 640, 480, 320, 200), (.native, 640, 480, 640, 480), (.native, 1000, 500, 667, 500),
            (.classic, 1000, 500, 320, 200),
        ]
        for (resolution, width, height, renderWidth, renderHeight) in sizes {
            renderer.resolution = resolution
            let target = try OffscreenPresentationTarget(device: renderer.device, width: width, height: height)
            #expect(try renderer.render(frame, to: target) == .rendered)
            let snapshot = try renderer.readTargets()
            #expect(
                snapshot.width == renderWidth && snapshot.height == renderHeight, "\(resolution) \(width)×\(height)")
            #expect(snapshot.objects.contains { $0 != 0 }, "the view is drawn at \(renderWidth)×\(renderHeight)")
        }
    }

    /// The source of every file a normal frame runs through.
    static func renderPathSource() throws -> String {
        let folder = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../Sources/QuakeMetalRenderer").standardized
        let files = [
            "MetalRenderer.swift", "MetalRenderer+Encoding.swift", "FramePlan.swift", "FramePlan+Brushes.swift",
            "FramePlan+Models.swift", "FramePlan+Effects.swift", "FaceVisibility.swift", "FrameSlots.swift",
            "GameDisplay.swift", "PresentationTarget.swift",
        ]
        return try files.map { try String(contentsOf: folder.appending(path: $0), encoding: .utf8) }.joined()
    }
}
