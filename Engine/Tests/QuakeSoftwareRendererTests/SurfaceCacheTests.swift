// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeClient
import Testing

@testable import QuakeSoftwareRenderer

/// The lit-surface cache stays within WinQuake's 600 KB and forgets every surface when a new level loads.
@Suite("Surface cache")
struct SurfaceCacheTests {
    private static func surface(bytes: Int, frame: Int) -> CachedSurface {
        CachedSurface(
            textureIndex: 0, lightAdjust: .init(repeating: 0), hasDynamicLight: false, width: 16,
            pixels: [UInt8](repeating: 1, count: bytes), lastUsedFrame: frame)
    }

    private static func key(_ surface: Int) -> SurfaceCacheKey {
        SurfaceCacheKey(face: FaceReference(brush: 0, surface: surface), mipLevel: 0)
    }

    @Test("Storing past the budget evicts the least recently used surfaces")
    func bounded() {
        var cache = SurfaceCache()
        let size = 64 * 1024
        for index in 0..<40 {
            cache.store(Self.surface(bytes: size, frame: index), for: Self.key(index))
            #expect(cache.byteCount <= SurfaceCache.byteBudget)
            #expect(cache.byteCount == cache.entries.values.reduce(0) { $0 + $1.pixels.count })
        }
        #expect(cache.entries.count == SurfaceCache.byteBudget / size)
        #expect(cache.entries[Self.key(0)] == nil, "the oldest surface stayed")
        #expect(cache.entries[Self.key(39)] != nil, "the newest surface was evicted")

        // Reusing a surface makes it the most recent, so the next eviction takes another.
        let reused = cache.reusable(Self.key(31), textureIndex: 0, lightAdjust: .init(repeating: 0), frame: 100)
        #expect(reused != nil)
        cache.store(Self.surface(bytes: size, frame: 101), for: Self.key(40))
        #expect(cache.entries[Self.key(31)] != nil)
        #expect(cache.entries[Self.key(32)] == nil)
    }

    @Test("Replacing a surface does not count its bytes twice")
    func replacing() {
        var cache = SurfaceCache()
        cache.store(Self.surface(bytes: 1000, frame: 1), for: Self.key(1))
        cache.store(Self.surface(bytes: 3000, frame: 2), for: Self.key(1))
        #expect(cache.byteCount == 3000)
        cache.removeAll()
        #expect(cache.byteCount == 0 && cache.entries.isEmpty)
    }

    @Test("A new level releases every cached surface of the old one")
    func releasedOnLevelChange() throws {
        let fixture = try RendererFixture()
        let renderer = try SoftwareRenderer(assets: fixture.assets)
        let camera = Camera(origin: SIMD3(-72, -48, 48), angles: SIMD3(10, 18, 0))
        let first = try #require(try fixture.firstFrame())
        renderer.renderView(try first.level(seenFrom: camera))
        renderer.renderView(try first.level(seenFrom: camera))
        #expect(!renderer.surfaceCache.entries.isEmpty)
        let oldLevelFrame = renderer.frameCount

        // A second player loads the map again. Its generation is also 1, but it is a new load of the level.
        let second = try #require(try fixture.firstFrame())
        #expect(second.world.identity != first.world.identity)
        renderer.renderView(try second.level(seenFrom: Camera(origin: SIMD3(0, 0, 32), angles: .zero)))
        let stale = renderer.surfaceCache.entries.values.filter { $0.lastUsedFrame <= oldLevelFrame }
        #expect(stale.isEmpty, "\(stale.count) surfaces survived the level change")
        #expect(renderer.surfaceCache.byteCount <= SurfaceCache.byteBudget)
    }
}
