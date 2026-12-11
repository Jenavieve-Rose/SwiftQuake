// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeAssets
import QuakeTestSupport
import Testing

@testable import QuakeClient
@testable import QuakeSoftwareRenderer

/// What each drawer does at equal depth, and which palette index it treats as a hole. WinQuake's rules:
/// alias models draw when `zi >> 16 >= depth` (d_polyse.c) and never mask; sprites draw when
/// `depth <= izi >> 16` and skip index 255 (d_sprite.c); particles draw when `depth <= izi` (d_part.c).
@Suite("Depth and mask rules")
struct DepthRuleTests {
    static let background: UInt8 = 7
    static let spriteColor: UInt8 = 9
    static let particleColor = 12

    // MARK: Alias triangles

    /// A triangle with corners at (10, 10), (30, 10) and (10, 30), all at `depth` in 16.16, over a background.
    private static func drawAliasTriangle(depth: Int32, over framebuffer: inout IndexedFramebuffer) {
        var setup = AliasDrawSetup()
        setup.skin = Array(repeating: SpriteRasterizer.transparentIndex, count: 64)
        setup.skinWidth = 8
        setup.colormap = (0..<(64 * 256)).map { UInt8(truncatingIfNeeded: $0) }
        var rasterizer = AliasRasterizer()
        let corners = [SIMD2<Int32>(10, 10), SIMD2(30, 10), SIMD2(10, 30)].map {
            FinalVertex(x: $0.x, y: $0.y, s: 0, t: 0, light: 0, depth: depth, flags: [])
        }
        rasterizer.drawSpans(corners[0], corners[1], corners[2], facesFront: true, setup: setup, into: &framebuffer)
    }

    private static func screen(depth: Int16) -> IndexedFramebuffer {
        var framebuffer = IndexedFramebuffer(width: 320, height: 200)
        framebuffer.pixels = Array(repeating: background, count: framebuffer.pixels.count)
        framebuffer.depth = Array(repeating: depth, count: framebuffer.depth.count)
        return framebuffer
    }

    @Test("Alias triangles draw over equal depth and not over nearer depth")
    func aliasDepthTies() {
        let inside = 15 * 320 + 15
        var tie = Self.screen(depth: 500)
        Self.drawAliasTriangle(depth: 500 << 16, over: &tie)
        #expect(tie.pixels[inside] != Self.background)
        #expect(tie.depth[inside] == 500)

        var nearer = Self.screen(depth: 501)
        Self.drawAliasTriangle(depth: 500 << 16, over: &nearer)
        #expect(nearer.pixels[inside] == Self.background)
        #expect(nearer.depth[inside] == 501)
    }

    @Test("Alias skins draw index 255 as an opaque colour")
    func aliasIndex255IsOpaque() {
        var framebuffer = Self.screen(depth: 0)
        Self.drawAliasTriangle(depth: 500 << 16, over: &framebuffer)
        let drawn = framebuffer.pixels.indices.filter { framebuffer.pixels[$0] != Self.background }
        #expect(drawn.count > 150)
        #expect(drawn.allSatisfy { framebuffer.pixels[$0] == 255 })
    }

    // MARK: Sprites and particles

    /// A renderer looking along +x from the origin with the full 320 by 200 view.
    private static func renderer(_ fixture: RendererFixture) throws -> SoftwareRenderer {
        let renderer = try SoftwareRenderer(assets: fixture.assets)
        renderer.projection = ViewProjection(viewSize: 120, fieldOfView: 90, intermission: false)
        renderer.view = ViewOrientation(camera: Camera(), screenEdges: renderer.projection.screenEdges)
        renderer.framebuffer = screen(depth: 0)
        return renderer
    }

    /// An 8 by 8 sprite facing the viewer: a checkerboard of `spriteColor` and the transparent index.
    private static var checkerSprite: SpriteModel {
        get throws {
            var file = ByteBuilder()
            file.append(signature: "IDSP")
            for value: Int32 in [1, SpriteModel.Orientation.viewParallel.rawValue] { file.append(value) }
            file.append(Float(8))
            for value: Int32 in [8, 8, 1] { file.append(value) }
            file.append(Float(0))
            for value: Int32 in [0, 0, -4, 4, 8, 8] { file.append(value) }
            file.append(bytes: (0..<64).map { ($0 / 8 + $0 % 8).isMultiple(of: 2) ? spriteColor : 255 })
            return try SpriteModel(data: file.data, file: "checker.spr")
        }
    }

    /// Draws one sprite: its spans are recorded for the row bands, then drawn, as at the end of
    /// R_DrawEntitiesOnList (BandDrawRecorder.swift).
    private func drawSprite(_ sprite: SpriteModel, pose: EntityPose, with renderer: SoftwareRenderer) {
        renderer.drawSprite(sprite, pose: pose)
        renderer.drawRecordedRows()
    }

    @Test("Sprites skip index 255 and draw over equal depth but not nearer depth")
    func spriteMaskAndTies() throws {
        let fixture = try RendererFixture()
        let renderer = try Self.renderer(fixture)
        var pose = EntityPose(id: 1)
        pose.origin = SIMD3(64, 0, 0)
        let sprite = try Self.checkerSprite
        drawSprite(sprite, pose: pose, with: renderer)
        let first = renderer.framebuffer
        let drawn = first.pixels.indices.filter { first.pixels[$0] == Self.spriteColor }
        let holes = first.pixels.indices.filter { first.pixels[$0] == Self.background && first.depth[$0] == 0 }
        #expect(!drawn.isEmpty)
        #expect(!first.pixels.contains(255), "a transparent texel was drawn")
        #expect(holes.count > 64_000 - 2 * drawn.count, "masked texels kept the background")

        for index in drawn { renderer.framebuffer.pixels[index] = Self.background }
        drawSprite(sprite, pose: pose, with: renderer)
        #expect(drawn.allSatisfy { renderer.framebuffer.pixels[$0] == Self.spriteColor }, "a tie was not drawn")

        for index in drawn {
            renderer.framebuffer.pixels[index] = Self.background
            renderer.framebuffer.depth[index] += 1
        }
        drawSprite(sprite, pose: pose, with: renderer)
        #expect(drawn.allSatisfy { renderer.framebuffer.pixels[$0] == Self.background }, "drew behind nearer depth")
    }

    @Test("Particles draw over equal depth but not nearer depth")
    func particleTies() throws {
        let fixture = try RendererFixture()
        let renderer = try Self.renderer(fixture)
        let particles = [Particle(origin: SIMD3(64, 0, 0), color: Self.particleColor)]
        renderer.drawParticles(particles)
        let color = UInt8(Self.particleColor)
        let drawn = renderer.framebuffer.pixels.indices.filter { renderer.framebuffer.pixels[$0] == color }
        #expect(!drawn.isEmpty)

        for index in drawn { renderer.framebuffer.pixels[index] = Self.background }
        renderer.drawParticles(particles)
        #expect(drawn.allSatisfy { renderer.framebuffer.pixels[$0] == color }, "a tie was not drawn")

        for index in drawn {
            renderer.framebuffer.pixels[index] = Self.background
            renderer.framebuffer.depth[index] += 1
        }
        renderer.drawParticles(particles)
        #expect(drawn.allSatisfy { renderer.framebuffer.pixels[$0] == Self.background }, "drew behind nearer depth")
    }
}
