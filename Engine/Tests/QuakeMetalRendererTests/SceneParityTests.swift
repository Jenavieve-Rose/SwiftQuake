// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Metal
import QuakeAssets
import QuakeClient
import QuakeMetalRenderer
import QuakeSoftwareRenderer
import QuakeTestSupport
import Testing

/// Both renderers fed the same retail demo frames, compared screen against screen.
@Suite(
    "Metal against software", .tags(.retailData, .parity),
    .enabled(if: MetalTestSupport.isAvailable, "needs a GPU and Game Files/id1"))
@MainActor
struct SceneParityTests {
    /// The two renderers' screens at one demo frame.
    struct Pair {
        let frame: RenderFrame
        let software: [RenderStage: IndexedFramebuffer]
        let softwareScreen: IndexedFramebuffer
        let metal: TargetSnapshot
        let viewRect: PixelRect
    }

    /// Plays `demo`, drawing every frame with both renderers, and keeps the pairs at `checkpoints`.
    static func pairs(demo: String, checkpoints: Set<Int>) throws -> [Int: Pair] {
        let assets = try MetalTestSupport.assets()
        let software = try SoftwareRenderer(assets: assets)
        let metal = try MetalRenderer(assets: assets)
        metal.keepsTargets = true
        software.settings.notifyTime = 0
        metal.settings.notifyTime = 0
        let recorder = StageRecorder()
        recorder.attach(to: software)
        let target = try OffscreenPresentationTarget(device: metal.device, width: 320, height: 240)
        var pairs: [Int: Pair] = [:]
        let last = checkpoints.max() ?? 0
        try MetalTestSupport.playDemo(demo, assets: assets) { frame in
            software.render(frame)
            try metal.render(frame, to: target)
            metal.waitUntilIdle()
            if checkpoints.contains(frame.number) {
                pairs[frame.number] = Pair(
                    frame: frame, software: recorder.screens, softwareScreen: software.framebuffer,
                    metal: try metal.readTargets(), viewRect: metal.viewRect)
            }
            return frame.number < last
        }
        return pairs
    }

    /// The checkpoint frames each demo is compared at, as in the software renderer's retail checkpoints.
    static let checkpoints: Set<Int> = [32, 128, 256]
    private static var cache: [String: [Int: Pair]] = [:]

    static func cachedPairs(_ demo: String) throws -> [Int: Pair] {
        if let pairs = cache[demo] { return pairs }
        let pairs = try pairs(demo: demo, checkpoints: checkpoints)
        cache[demo] = pairs
        return pairs
    }

    @Test("T7.4: the status bar's 15,360 pixels are identical to software", arguments: ["demo1", "demo2", "demo3"])
    func statusBar(demo: String) throws {
        let pairs = try Self.cachedPairs(demo)
        #expect(pairs.count == Self.checkpoints.count)
        for (number, pair) in pairs {
            let rows = (200 - 48)..<200
            let software = Array(pair.softwareScreen.rows(rows))
            let metal = Array(pair.metal.screen[(rows.lowerBound * 320)..<(rows.upperBound * 320)])
            #expect(software.count == 15_360)
            let differing = zip(software, metal).count(where: { $0 != $1 })
            #expect(differing == 0, "\(demo) frame \(number): \(differing) status bar pixels differ")
        }
    }

    @Test("T7.5: named scene probes match", arguments: ["demo1", "demo2", "demo3"])
    func sceneProbes(demo: String) throws {
        for (number, pair) in try Self.cachedPairs(demo).sorted(by: { $0.key < $1.key }) {
            let probes = SceneProbes(pair: pair)
            let name = "\(demo) frame \(number)"
            #expect(probes.undrawn == 0, "\(name): view pixels nothing drew")
            #expect(probes.flatRegions.count >= 50, "\(name): \(probes.flatRegions.count) flat-region probes")
            let flatShare = 1 - Double(probes.flatMismatches.count) / Double(max(probes.flatRegions.count, 1))
            #expect(flatShare >= 0.995, "\(name): flat regions differ at \(probes.flatMismatches)")
            #expect(probes.worldFaceMatch >= 0.9, "\(name): world faces match \(probes.worldFaceMatch)")
            #expect(probes.viewMatch >= 0.9, "\(name): view matches \(probes.viewMatch)")
        }
    }
}

/// The probes T7.5 names, worked out for one pair of screens.
///
/// - **Undrawn**: view pixels no object drew. The world is sealed, so there must be none.
/// - **Flat regions**: the centres of 3 by 3 blocks the software renderer filled with one index. An edge
///   landing one pixel apart cannot change these; 99.5% must be identical. The rare exceptions are a light
///   step falling on the neighbouring surface-cache texel, and a skin seam on the weapon.
/// - **World faces** and **view**: the share of identical indices over world faces and over the whole view.
///   WinQuake interpolates textures affinely across 16-pixel spans and snaps model vertices to whole pixels;
///   the GPU samples every pixel centre, so texel boundaries may land one pixel apart.
@MainActor
struct SceneProbes {
    let undrawn: Int
    let flatRegions: [SIMD2<Int>]
    let flatMismatches: [SIMD2<Int>]
    let worldFaceMatch: Double
    let viewMatch: Double

    init(pair: SceneParityTests.Pair) {
        let software = pair.software[.particles]?.pixels ?? []
        let metal = pair.metal
        let rect = pair.viewRect
        var undrawn = 0
        var worldTotal = 0
        var worldSame = 0
        var viewSame = 0
        for y in rect.y..<rect.bottom {
            for x in rect.x..<rect.right {
                let object = metal.object(x: x, y: y)
                let same = software.indices.contains(y * 320 + x) && software[y * 320 + x] == metal.index(x: x, y: y)
                if object == .none { undrawn += 1 }
                if same { viewSame += 1 }
                if object.kind == .worldFace {
                    worldTotal += 1
                    if same { worldSame += 1 }
                }
            }
        }
        var flat: [SIMD2<Int>] = []
        for y in stride(from: rect.y + 1, to: rect.bottom - 1, by: 3) {
            for x in stride(from: rect.x + 1, to: rect.right - 1, by: 3) {
                let centre = software[y * 320 + x]
                let uniform = (-1...1).allSatisfy { dy in
                    (-1...1).allSatisfy { software[(y + dy) * 320 + x + $0] == centre }
                }
                if uniform { flat.append(SIMD2(x, y)) }
            }
        }
        self.undrawn = undrawn
        flatRegions = flat
        flatMismatches = flat.filter { software[$0.y * 320 + $0.x] != metal.index(x: $0.x, y: $0.y) }
        worldFaceMatch = Double(worldSame) / Double(max(worldTotal, 1))
        viewMatch = Double(viewSame) / Double(max(rect.width * rect.height, 1))
    }
}
