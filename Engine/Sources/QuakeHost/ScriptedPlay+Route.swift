// SPDX-License-Identifier: GPL-2.0-or-later
// The route driver of Reference/capture.c (route, Ref_EncounterTouch), run on the Swift session.
import Foundation
import QuakeAssets
import QuakeClient
import QuakeServer
import QuakeVM

extension ScriptedPlay {
    /// What a route run recorded: a row per signed-on frame and the buttons and exits touched.
    public struct RouteRecord: Sendable, Equatable {
        public var table = "tick\twaypoint\tx\ty\tz\thealth\tshells\titems\tmap\n"
        public var contacts = ""
    }

    /// Walks `legs` through `e1m1`, firing all the way, until the player reaches `e1m2`.
    public static func route(_ legs: [Waypoint], assets: GameAssets) throws -> RouteRecord {
        guard var target = legs.first else { throw ScriptError("Invalid route") }
        var session = try retailSession(assets: assets)
        session.recordsPlayerTouches = true
        var record = RouteRecord()
        var contactCount = 0
        var leg = 0
        var age = 0
        var isMoving = false
        for tick in 0..<12_000 {
            if session.client.isSignedOn, let server = session.server {
                let origin = server.status(of: EntityID(1)).origin
                var offset = target.target - SIMD2(origin.x, origin.y)
                var distance = hypot(offset.x, offset.y)
                record.table += row("\(tick)\t\(leg)", server: server)
                if server.levelName == "e1m2" { return record }
                if !isMoving {
                    session.enqueue("+attack\n+forward\n")
                    isMoving = true
                }
                if leg < legs.count, distance < target.radius, origin.z < target.maximumHeight {
                    leg += 1
                    age = 0
                    if leg < legs.count { target = legs[leg] }  // Past the last leg the target stays.
                    offset = target.target - SIMD2(origin.x, origin.y)
                    distance = hypot(offset.x, offset.y)
                }
                age += 1
                guard age <= 600 else {
                    throw ScriptError("Stalled waypoint \(leg) at \(origin.x) \(origin.y) \(origin.z)")
                }
                steer(&session, offset: offset, distance: distance, target: target, age: age)
            }
            session.advance(by: frameDuration)
            if let error = session.lastError { throw ScriptError(error) }
            if let server = session.server, server.levelName == "e1m1" {
                record.contacts += newContacts(server, after: &contactCount)
            }
        }
        throw ScriptError("Route exceeded frame budget")
    }

    /// Turns toward the target, sets the run speed for the distance left and jumps on stair legs.
    private static func steer(
        _ session: inout GameSession, offset: SIMD2<Float>, distance: Float, target: Waypoint, age: Int
    ) {
        session.viewAngles.y = Float(Double(atan2(offset.y, offset.x) * 180) / Double.pi)
        let stopDistance: Float = target.radius < 10 ? 3 : 12
        let speed = distance < stopDistance ? 0 : min(320, distance * 8)
        session.setVariable(named: "cl_forwardspeed", to: String(format: "%f", Double(speed)))
        let jumps = target.maximumHeight == 4096 && age > 65 && age % 35 == 0
        session.enqueue(jumps ? "+jump\n" : "-jump\n")
    }

    /// Buttons and level exits touched for the first time since the last call.
    private static func newContacts(_ server: GameServer, after count: inout Int) -> String {
        let touches = server.playerTouches.dropFirst(count)
        count = server.playerTouches.count
        var text = ""
        for entity in touches {
            let name = server.className(of: entity)
            if ["button", "func_button", "trigger_changelevel"].contains(name) { text += "\(entity.index)\t\(name)\n" }
        }
        return text
    }
}
