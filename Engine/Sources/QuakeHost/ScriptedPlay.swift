// SPDX-License-Identifier: GPL-2.0-or-later
// The drivers of Reference/capture.c (encounter, route and Ref_EncounterTouch), run on the Swift
// session so the two engines can be compared row by row.
import Foundation
import QuakeAssets
import QuakeClient
import QuakeFoundation
import QuakeNetworking
import QuakeServer
import QuakeVM

/// Plays retail `e1m1` from a script at 60 host frames a second and records the player.
public enum ScriptedPlay {
    public static let frameDuration: Float = 1.0 / 60

    /// A route leg: walk toward `target` until within `radius` and below `maximumHeight`.
    /// A leg whose height limit is 4096 jumps now and then to get over steps.
    public struct Waypoint: Sendable, Equatable {
        public var target: SIMD2<Float>
        public var radius: Float
        public var maximumHeight: Float

        /// Reads the route table: a header line, then `x y radius max_z` per leg.
        public static func parse(_ text: String) throws(ScriptError) -> [Waypoint] {
            let numbers = text.split(separator: "\n").dropFirst().joined(separator: " ")
                .split(whereSeparator: \.isWhitespace).map { Float($0) }
            guard numbers.count.isMultiple(of: 4), !numbers.isEmpty else { throw ScriptError("Invalid route") }
            var legs: [Waypoint] = []
            for start in stride(from: 0, to: numbers.count, by: 4) {
                guard let x = numbers[start], let y = numbers[start + 1], let radius = numbers[start + 2],
                    let height = numbers[start + 3]
                else { throw ScriptError("Invalid route") }
                legs.append(Waypoint(target: [x, y], radius: radius, maximumHeight: height))
            }
            return legs
        }
    }

    public struct ScriptError: Error, Sendable, CustomStringConvertible {
        public let description: String
        init(_ description: String) { self.description = description }
    }

    /// A session at the start of a retail game: `quake.rc` runs, then `+map e1m1`. Only the
    /// scripts inside the pack files run, as in the C reference's run folder, so a player's own
    /// `config.cfg` (always run, say) cannot change the result.
    public static func retailSession(
        assets: GameAssets, map: String = "e1m1", profile: EngineProfile? = nil
    ) throws -> GameSession {
        var session = try GameSession(assets: assets)
        session.forcedProfile = profile
        session.start(scripts: PackScriptsOnly(files: assets.files), launchArguments: ["+map", map])
        return session
    }

    public struct PackScriptsOnly: ScriptSource {
        let files: GameFileSystem

        public init(files: GameFileSystem) { self.files = files }

        public func script(named name: String) -> String? {
            guard let file = try? files.file(name), file.source.lowercased().hasSuffix(".pak") else { return nil }
            return PackedScripts(files: files).script(named: name)
        }
    }

    /// The player's row in the C capture's format.
    static func row(_ prefix: String, server: GameServer) -> String {
        let status = server.status(of: EntityID(1))
        let fields = [
            String(format: "%.9g", Double(status.origin.x)), String(format: "%.9g", Double(status.origin.y)),
            String(format: "%.9g", Double(status.origin.z)), String(Int32(saturating: status.health)),
            String(Int32(saturating: status.shells)), String(Int32(saturating: status.items)), server.levelName,
        ]
        return ([prefix] + fields).joined(separator: "\t") + "\n"
    }

    /// The encounter: once signed on, run forward; fire from the 61st frame; 120 rows.
    public static func encounter(
        assets: GameAssets, map: String = "e1m1", profile: EngineProfile? = nil
    ) throws -> String {
        var session = try retailSession(assets: assets, map: map, profile: profile)
        return try playEncounter(&session)
    }

    /// Every message the server delivered to its local client during the encounter, for the wire golden.
    public static func encounterDatagrams(assets: GameAssets) throws -> [ChannelMessage] {
        var session = try retailSession(assets: assets)
        session.recordsServerDatagrams = true
        _ = try playEncounter(&session)
        return session.takeServerDatagrams()
    }

    private static func playEncounter(_ session: inout GameSession) throws -> String {
        var table = "tick\tx\ty\tz\thealth\tshells\titems\tmap\n"
        var played = 0
        for _ in 0..<600 where played < 120 {
            if session.client.isSignedOn, let server = session.server {
                if played == 0 { session.enqueue("+forward\n") }
                if played == 61 { session.enqueue("+attack\n") }
                table += row(String(played), server: server)
                played += 1
            }
            session.advance(by: frameDuration)
            if let error = session.lastError { throw ScriptError(error) }
        }
        guard played == 120 else { throw ScriptError("Local encounter signon failed") }
        return table
    }
}
