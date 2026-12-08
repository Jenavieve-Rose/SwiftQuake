// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeTestSupport
import QuakeVM
import Testing

@testable import QuakeServer

/// T6.2: the world builtins monsters rely on, run on retail `e1m1` with a player signed on.
/// A soldier is moved into the open start room, 100 units ahead of the player.
@Suite("World builtins", .tags(.retailData), .enabled(if: RetailData.isAvailable))
struct WorldBuiltinTests {
    static let player = EntityID(1)

    /// The level, the soldier and the floor height it stands at in front of the player.
    static func soldierAheadOfPlayer() throws -> (level: RetailServer, soldier: EntityID, floor: Float) {
        var level = try RetailServer()
        try level.signOn()
        let soldier = try #require(level.server.entities(ofClass: "monster_army").first)
        let ahead = level.server[player, \.origin] + SIMD3(0, 100, 30)
        try level.server.place(soldier, at: ahead)
        try level.server.call(.dropToFloor, self: soldier)
        #expect(level.server.returned(as: Float.self) == 1)
        return (level, soldier, level.server[soldier, \.origin].z)
    }

    @Test("droptofloor lands on the floor below and fails in solid")
    func dropToFloor() throws {
        var (level, soldier, floor) = try Self.soldierAheadOfPlayer()
        #expect(floor < level.server[Self.player, \.origin].z + 30)
        #expect(level.server.flags(of: soldier).contains(.onGround))
        #expect(level.server[soldier, \.groundEntity] == .world)

        let buried = SIMD3<Float>(9000, 9000, 9000)
        try level.server.place(soldier, at: buried)
        try level.server.call(.dropToFloor, self: soldier)
        #expect(level.server.returned(as: Float.self) == 0)
        #expect(level.server[soldier, \.origin] == buried)
    }

    @Test("walkmove steps a grounded monster and refuses one in the air")
    func walkMove() throws {
        var (level, soldier, _) = try Self.soldierAheadOfPlayer()
        let start = level.server[soldier, \.origin]
        try level.server.call(.walkMove, self: soldier) { globals in
            globals.setArgument(0, to: Float(270))  // Toward the player.
            globals.setArgument(1, to: Float(8))
        }
        #expect(level.server.returned(as: Float.self) == 1)
        let step = level.server[soldier, \.origin] - start
        #expect(abs(step.y + 8) < 0.001 && abs(step.x) < 0.001)

        level.server.setFlags(level.server.flags(of: soldier).subtracting(.onGround), of: soldier)
        let lifted = level.server[soldier, \.origin]
        try level.server.call(.walkMove, self: soldier) { globals in
            globals.setArgument(0, to: Float(270))
            globals.setArgument(1, to: Float(8))
        }
        #expect(level.server.returned(as: Float.self) == 0)
        #expect(level.server[soldier, \.origin] == lifted)
    }

    @Test("movetogoal closes on the goal at most the distance given")
    func moveToGoal() throws {
        var (level, soldier, _) = try Self.soldierAheadOfPlayer()
        level.server[soldier, \.goalEntity] = Self.player
        level.server[soldier, \.idealYaw] = 270
        let start = level.server[soldier, \.origin]
        try level.server.call(.moveToGoal, self: soldier) { $0.setArgument(0, to: Float(10)) }
        let step = level.server[soldier, \.origin] - start
        let distance = (step.x * step.x + step.y * step.y).squareRoot()
        #expect(distance > 0 && distance <= 10.001)

        level.server.setFlags(level.server.flags(of: soldier).subtracting(.onGround), of: soldier)
        let stalled = level.server[soldier, \.origin]
        try level.server.call(.moveToGoal, self: soldier) { $0.setArgument(0, to: Float(10)) }
        #expect(level.server[soldier, \.origin] == stalled)
    }

    @Test("checkclient finds a visible living player and ignores a dead one")
    func checkClient() throws {
        var (level, soldier, _) = try Self.soldierAheadOfPlayer()
        try level.server.call(.checkClient, self: soldier)
        #expect(level.server.returned(as: EntityID.self) == Self.player)
        level.server[Self.player, \.health] = 0
        try level.server.call(.checkClient, self: soldier)
        #expect(level.server.returned(as: EntityID.self) == .world)
    }

    @Test("aim bends the pitch toward a target near the line and keeps a clear miss")
    func aim() throws {
        var (level, soldier, _) = try Self.soldierAheadOfPlayer()
        let raised = level.server[soldier, \.origin] + SIMD3(0, 0, 30)
        try level.server.place(soldier, at: raised)
        let forward = SIMD3<Float>(0.2, 1, 0) / (Float(1.04)).squareRoot()
        let forwardGlobal = level.server.runtime.globals.forward
        try level.server.call(.aim, self: Self.player) { globals in
            globals[forwardGlobal] = forward
            globals.setArgument(0, to: Self.player)
            globals.setArgument(1, to: Float(1000))
        }
        let toward = raised - level.server[Self.player, \.origin]
        var expected = forward * (toward.x * forward.x + toward.y * forward.y + toward.z * forward.z)
        expected.z = toward.z
        expected /= (expected * expected).sum().squareRoot()
        let aimed = level.server.returned(as: SIMD3<Float>.self)
        let error = aimed - expected
        #expect((error * error).max() < 1e-12)

        let down = SIMD3<Float>(0, 0, -1)
        try level.server.call(.aim, self: Self.player) { globals in
            globals[forwardGlobal] = down
            globals.setArgument(0, to: Self.player)
            globals.setArgument(1, to: Float(1000))
        }
        #expect(level.server.returned(as: SIMD3<Float>.self) == down)
    }
}
