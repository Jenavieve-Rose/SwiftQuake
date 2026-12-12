// SPDX-License-Identifier: GPL-2.0-or-later
// `cl_smoothmotion`: the picture moves on every refresh of a fast screen, and the game does not notice.
import QuakeAssets
import QuakeClient
import QuakeCommands
import QuakeTestSupport
import Testing

@testable import QuakeHost

@Suite("Smooth motion", .tags(.retailData), .enabled(if: RetailData.isAvailable))
struct SmoothMotionTests {
    /// e1m1 with mouse look held, run for two seconds at `rate` refreshes a second.
    private static func session(smooth: Bool, rate: Float) throws -> GameSession {
        let assets = try GameAssets(directory: try #require(RetailData.directory))
        var session = try GameSession(assets: assets, transport: nil)
        session.setVariable(named: "cl_smoothmotion", to: smooth ? "1" : "0")
        session.enqueue("map e1m1\n+mlook\n")
        for _ in 0..<Int(2 * rate) { session.advance(by: 1 / rate) }
        try #require(session.client.isSignedOn)
        return session
    }

    @Test("The game plays the same whether or not the picture is smoothed", arguments: [Float(60), 120, 144, 240])
    func gameIsUnchanged(rate: Float) throws {
        var smooth = try Self.session(smooth: true, rate: rate)
        var plain = try Self.session(smooth: false, rate: rate)
        smooth.enqueue("+forward\n+attack\n")
        plain.enqueue("+forward\n+attack\n")
        for refresh in 0..<Int(4 * rate) {
            let motion = InputEvent.pointerMotion(SIMD2(refresh.isMultiple(of: 3) ? 2 : -1, 1))
            smooth.enqueue(motion)
            plain.enqueue(motion)
            let ran = smooth.advance(by: 1 / rate)
            #expect((ran == nil) == (plain.advance(by: 1 / rate) == nil))
            _ = smooth.displayFrame
            let a = try #require(smooth.latestRenderFrame)
            let b = try #require(plain.latestRenderFrame)
            try #require(a.number == b.number && a.entities == b.entities && a.camera == b.camera)
            try #require(a.particles == b.particles && a.lights == b.lights && a.palette == b.palette)
            let shown = try #require(plain.displayFrame)
            try #require(shown.camera == b.camera && shown.entities == b.entities, "off is WinQuake's picture")
        }
    }

    @Test("At 60 Hz each frame is shown whole, with no delay")
    func everyRefreshRunsAFrame() throws {
        var session = try Self.session(smooth: true, rate: 60)
        session.enqueue("+forward\n")
        for _ in 0..<30 {
            #expect(session.advance(by: 1 / 60) != nil)
            let shown = try #require(session.displayFrame)
            let latest = try #require(session.latestRenderFrame)
            #expect(shown.camera == latest.camera && shown.entities == latest.entities)
        }
    }

    @Test("At 120 Hz running moves the eye evenly on every refresh")
    func evenSteps() throws {
        var session = try Self.session(smooth: true, rate: 120)
        session.enqueue("+forward\n")
        for _ in 0..<60 { session.advance(by: 1 / 120) }
        var places: [SIMD3<Float>] = []
        var hostFrames = 0
        for _ in 0..<24 {
            if session.advance(by: 1 / 120) != nil { hostFrames += 1 }
            places.append(try #require(session.displayFrame).camera.origin)
        }
        #expect(hostFrames == 12, "the game still runs 60 times a second")
        let steps = zip(places.dropFirst(), places).map { next, last in
            let way = next - last
            return (way.x * way.x + way.y * way.y).squareRoot()
        }
        let mean = steps.reduce(0, +) / Float(steps.count)
        #expect(mean > 0.5)
        #expect(steps.allSatisfy { abs($0 - mean) < mean * 0.1 }, "\(steps)")
    }

    @Test("The mouse turns the view on the refresh it moves, evenly")
    func mouseIsImmediate() throws {
        var session = try Self.session(smooth: true, rate: 120)
        var last = try #require(session.displayFrame).camera.angles
        var weapon = try #require(session.displayFrame?.viewWeapon).angles
        let turn = -10 * MoveSettings().sensitivity * MoveSettings().mouseYaw
        for _ in 0..<20 {
            session.enqueue(.pointerMotion(SIMD2(10, 10)))
            session.advance(by: 1 / 120)
            let frame = try #require(session.displayFrame)
            #expect(abs(Self.wrapped(frame.camera.angles.y - last.y) - turn) < 0.02)
            #expect(abs(frame.camera.angles.x - last.x + turn) < 0.02)
            let gun = try #require(frame.viewWeapon).angles
            #expect(abs(Self.wrapped(gun.y - weapon.y) - turn) < 0.02)
            last = frame.camera.angles
            weapon = gun
        }
    }

    @Test("A jump too far to be movement is shown at once")
    func teleportsSnap() throws {
        var session = try Self.session(smooth: true, rate: 120)
        let before = try #require(session.latestRenderFrame)
        session.enqueue("map start\n")
        for _ in 0..<240 {
            session.advance(by: 1 / 120)
            guard let shown = session.displayFrame, let latest = session.latestRenderFrame else { continue }
            if latest.world.identity != before.world.identity {
                #expect(shown.camera.origin == latest.camera.origin)
                break
            }
        }
        #expect(session.latestRenderFrame?.world.identity != before.world.identity)
    }

    private static func wrapped(_ angle: Float) -> Float { angle - 360 * (angle / 360).rounded() }
}
