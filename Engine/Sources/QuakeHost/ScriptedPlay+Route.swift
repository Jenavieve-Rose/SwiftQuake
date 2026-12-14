// SPDX-License-Identifier: GPL-2.0-or-later
// The route driver of Reference/capture.c (route, Ref_EncounterTouch), run on the Swift session.
import Foundation
import QuakeAssets
import QuakeClient
import QuakeServer
import QuakeVM

extension ScriptedPlay {
    /// What a route run recorded: a row per signed-on frame and the buttons and exits touched.
    ///
    /// ``ScriptedPlay/route(_:assets:)`` returns one. Both parts are tab-separated text in the C capture's
    /// format, so they can be compared with the reference engine's output.
    ///
    /// ```swift
    /// let record = try ScriptedPlay.route(legs, assets: assets)
    /// print(record.table, record.contacts)
    /// ```
    public struct RouteRecord: Sendable, Equatable {
        /// The player's rows: a header, then one row for each signed-on frame, starting with the tick and
        /// the leg being walked.
        public var table = "tick\twaypoint\tx\ty\tz\thealth\tshells\titems\tmap\n"

        /// The buttons and level exits the player touched, one line each: the entity number, a tab and the
        /// class name.
        public var contacts = ""
    }

    /// Walks `legs` through `e1m1`, firing all the way, until the player reaches `e1m2`.
    ///
    /// The player holds forward and attack from the first signed-on frame. Each frame the player turns
    /// toward the current leg's target and slows down near it; a leg is done when the player is within its
    /// radius and below its height limit. After the last leg the target stays. A leg that takes more than
    /// 600 frames is a stall.
    ///
    /// ```swift
    /// let legs = try ScriptedPlay.Waypoint.parse(routeText)
    /// let record = try ScriptedPlay.route(legs, assets: assets)
    /// ```
    ///
    /// - Parameters:
    ///   - legs: The route, in order. It mustn't be empty.
    ///   - assets: The retail game's data.
    /// - Returns: The rows and contacts recorded up to and including the first frame on `e1m2`.
    /// - Throws: ``ScriptError`` for an empty route, a stalled leg, a session error, or more than 12,000
    ///   frames without reaching `e1m2`.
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
    ///
    /// The speed is 8 times the distance, at most 320, and 0 inside 3 units of a leg whose radius is under
    /// 10 or 12 units of any other. A leg with a height limit of 4096 jumps every 35th frame after the
    /// 65th.
    ///
    /// - Parameters:
    ///   - session: The session whose view angle, speed and jump button are set.
    ///   - offset: The vector from the player to the target in the `xy` plane, in world units.
    ///   - distance: The length of `offset`.
    ///   - target: The leg being walked.
    ///   - age: How many frames the leg has taken.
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

    /// Returns the buttons and level exits touched for the first time since the last call.
    ///
    /// - Parameters:
    ///   - server: The running server, whose list of player touches grows over time.
    ///   - count: How many touches earlier calls have seen. The call updates it to the current total.
    /// - Returns: One `entity`, tab, `class name` line for each new touch of a `button`, `func_button` or
    ///   `trigger_changelevel`.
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
