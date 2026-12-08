// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeTestSupport
import QuakeVM
import Testing

@testable import QuakeServer

/// T6.3: a door carrying two riders on retail `e1m1`. When the second rider cannot move, the
/// door, its clock and the rider already pushed all go back, and the door's `blocked` runs.
@Suite("Pushers", .tags(.retailData), .enabled(if: RetailData.isAvailable))
struct PusherTests {
    struct Scene {
        var level: RetailServer
        let door: EntityID
        let riders: [EntityID]
        let doorOrigin: SIMD3<Float>
        let riderOrigins: [SIMD3<Float>]
    }

    /// A closed door that reverses when blocked, rising one unit a frame, with two boxes riding
    /// it in the open start room.
    static func scene() throws -> Scene {
        var level = try RetailServer()
        try level.signOn()
        let wait = try level.program.field("wait", as: Float.self)
        let door = try #require(
            level.server.entities(ofClass: "door").first {
                level.server.machine.entities[$0, wait] >= 0 && !level.server[$0, \.blocked].isNone
            })
        level.server[door, \.velocity] = SIMD3(0, 0, 60)
        level.server[door, \.nextThink] = level.server[door, \.localTime] + 100
        let start = level.server[EntityID(1), \.origin]
        var riders: [EntityID] = []
        for offset in [SIMD3<Float>(0, 60, 8), SIMD3(0, 140, 8)] {
            let rider = try level.server.spawnBox(at: start + offset)
            #expect(try !level.server.isStuck(rider))
            level.server.setFlags(.onGround, of: rider)
            level.server[rider, \.groundEntity] = door
            riders.append(rider)
        }
        return Scene(
            level: level, door: door, riders: riders, doorOrigin: level.server[door, \.origin],
            riderOrigins: riders.map { level.server[$0, \.origin] })
    }

    @Test("A free push carries the door and both riders")
    func freePush() throws {
        var scene = try Self.scene()
        try scene.level.server.runPusher(scene.door)
        let lift = SIMD3<Float>(0, 0, 1)
        #expect(scene.level.server[scene.door, \.origin] == scene.doorOrigin + lift)
        for (rider, origin) in zip(scene.riders, scene.riderOrigins) {
            #expect(scene.level.server[rider, \.origin] == origin + lift)
        }
    }

    @Test("A blocked push restores the door, its clock and every rider")
    func blockedPush() throws {
        var scene = try Self.scene()
        _ = try scene.level.server.spawnBox(at: scene.riderOrigins[1], isFixed: true)  // Wedges the second rider.
        let localTime = scene.level.server[scene.door, \.localTime]
        try scene.level.server.runPusher(scene.door)
        #expect(scene.level.server[scene.door, \.origin] == scene.doorOrigin)
        #expect(scene.level.server[scene.door, \.localTime] == localTime)
        for (rider, origin) in zip(scene.riders, scene.riderOrigins) {
            #expect(scene.level.server[rider, \.origin] == origin)
        }
        // `door_blocked` reversed the closed door, which stops it where it is.
        #expect(scene.level.server[scene.door, \.velocity] == .zero)
    }
}
