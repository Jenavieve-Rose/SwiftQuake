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

/// Plays a level from a script at 60 host frames a second and records the player.
///
/// These are the drivers of `Reference/capture.c` run on the Swift session, so that the two engines can be
/// compared row by row. This type holds what they share: the session setup, the route legs and the player's
/// row. The drivers are:
///
/// - ``route(_:assets:)``: Walks a list of legs through retail `e1m1`.
/// - ``campaign(assets:map:observe:)``: Visits one level's secrets, runes and exit.
/// - ``encounter(assets:map:profile:)``: Runs forward and fires for 120 frames, on `e1m1` unless told
///   otherwise, and under a chosen engine profile if one is given.
///
/// ``campaignRecording(assets:map:)`` and ``encounterDatagrams(assets:)`` play the same scripts and also
/// return every message the server delivered to its client, for the wire golden.
///
/// ```swift
/// let table = try ScriptedPlay.encounter(assets: assets)
/// ```
public enum ScriptedPlay {
    /// The length of one host frame in seconds, 1/60.
    public static let frameDuration: Float = 1.0 / 60

    /// A route leg: walk toward `target` until within `radius` and below `maximumHeight`.
    ///
    /// A leg whose height limit is 4096 jumps now and then to get over steps. A route is a list of legs
    /// that ``route(_:assets:)`` walks in order; ``parse(_:)`` reads them from a table.
    ///
    /// ```swift
    /// let legs = try ScriptedPlay.Waypoint.parse("x y radius max_z\n480 -352 32 4096\n")
    /// ```
    public struct Waypoint: Sendable, Equatable {
        /// The point to walk toward, as `x` and `y` in world units.
        public var target: SIMD2<Float>

        /// How close to `target` the player must get, in world units, for the leg to be done.
        public var radius: Float

        /// The height the player must be below for the leg to be done, in world units.
        public var maximumHeight: Float

        /// Reads the route table.
        ///
        /// The first line is a header and is skipped. The rest is numbers separated by white space, four
        /// to a leg: `x y radius max_z`.
        ///
        /// - Parameter text: The table's text.
        /// - Returns: One leg for each group of four numbers.
        /// - Throws: ``ScriptError`` when there are no numbers, a count that isn't a multiple of four, or a
        ///   value that isn't a number.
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

    /// A failure in a scripted run, such as a bad route table or a level that never signed on.
    ///
    /// The scripted drivers throw it with a message that says what went wrong, or the session's own error
    /// text when the game stopped.
    public struct ScriptError: Error, Sendable, CustomStringConvertible {
        /// The message to show.
        public let description: String

        /// Creates an error that carries `description`.
        ///
        /// - Parameter description: The message to show.
        init(_ description: String) { self.description = description }
    }

    /// Returns a session at the start of a retail game.
    ///
    /// `quake.rc` runs, then `+map` with the level's name. Only the scripts inside the pack files run, as in
    /// the C reference's run folder, so a player's own `config.cfg` (always run, say) cannot change the
    /// result.
    ///
    /// ```swift
    /// var session = try ScriptedPlay.retailSession(assets: assets)
    /// session.advance(by: ScriptedPlay.frameDuration)
    /// ```
    ///
    /// - Parameters:
    ///   - assets: The game's data.
    ///   - map: The name of the level to start, `e1m1` by default.
    ///   - profile: The engine profile every level of the session loads with, or `nil` to choose one for each
    ///     level from its content, as the game does.
    /// - Returns: A started session, which loads the level as its first frames run.
    /// - Throws: The error from creating the session.
    public static func retailSession(
        assets: GameAssets, map: String = "e1m1", profile: EngineProfile? = nil
    ) throws -> GameSession {
        var session = try GameSession(assets: assets)
        session.forcedProfile = profile
        session.start(scripts: PackScriptsOnly(files: assets.files), launchArguments: ["+map", map])
        return session
    }

    /// A script source that serves only scripts stored in pack files.
    ///
    /// A script in a loose file, such as the player's `config.cfg`, is ignored, which keeps a scripted run
    /// repeatable. ``retailSession(assets:map:profile:)`` and the campaign driver use it.
    ///
    /// ```swift
    /// session.start(scripts: ScriptedPlay.PackScriptsOnly(files: assets.files))
    /// ```
    public struct PackScriptsOnly: ScriptSource {
        /// The game's files, searched for the script.
        let files: GameFileSystem

        /// Creates a source over a game's files.
        ///
        /// - Parameter files: The game's files.
        public init(files: GameFileSystem) { self.files = files }

        /// Returns the script called `name` if a pack file holds it.
        ///
        /// - Parameter name: The script's file name.
        /// - Returns: The script's text, or `nil` when the file is missing or isn't inside a `.pak`.
        public func script(named name: String) -> String? {
            guard let file = try? files.file(name), file.source.lowercased().hasSuffix(".pak") else { return nil }
            return PackedScripts(files: files).script(named: name)
        }
    }

    /// Returns the player's row in the C capture's format.
    ///
    /// The row is tab-separated: the prefix, the origin's `x`, `y` and `z` printed with `%.9g`, health,
    /// shells, the item bits and the level name, ending with a newline. Entity 1 is the player.
    ///
    /// - Parameters:
    ///   - prefix: The row's first column, such as the tick number.
    ///   - server: The running server to read the player from.
    /// - Returns: One line of the table.
    static func row(_ prefix: String, server: GameServer) -> String {
        let status = server.status(of: EntityID(1))
        let fields = [
            String(format: "%.9g", Double(status.origin.x)), String(format: "%.9g", Double(status.origin.y)),
            String(format: "%.9g", Double(status.origin.z)), String(Int32(saturating: status.health)),
            String(Int32(saturating: status.shells)), String(Int32(saturating: status.items)), server.levelName,
        ]
        return ([prefix] + fields).joined(separator: "\t") + "\n"
    }

    /// Runs the encounter and returns its table.
    ///
    /// Once the client is signed on, the player runs forward, then also fires from tick 61. The table has a
    /// header and 120 rows, one for each frame played, numbered from tick 0.
    ///
    /// ```swift
    /// let table = try ScriptedPlay.encounter(assets: assets)
    /// ```
    ///
    /// - Parameters:
    ///   - assets: The game's data.
    ///   - map: The name of the level to play, `e1m1` by default.
    ///   - profile: The engine profile to play under, or `nil` to choose one from the level's content.
    /// - Returns: The table, with a `tick x y z health shells items map` header.
    /// - Throws: ``ScriptError`` when the session reports an error or 120 frames aren't played within 600
    ///   host frames, or the error from creating the session.
    public static func encounter(
        assets: GameAssets, map: String = "e1m1", profile: EngineProfile? = nil
    ) throws -> String {
        var session = try retailSession(assets: assets, map: map, profile: profile)
        return try playEncounter(&session)
    }

    /// Runs the encounter on `e1m1` and returns every message the server delivered to its local client.
    ///
    /// The messages are for the wire golden, which holds a digest of them. The run is the one
    /// ``encounter(assets:map:profile:)`` makes with its default level and profile.
    ///
    /// ```swift
    /// let datagrams = try ScriptedPlay.encounterDatagrams(assets: assets)
    /// let line = WireGolden.line(name: "encounter/e1m1", datagrams: datagrams)
    /// ```
    ///
    /// - Parameter assets: The retail game's data.
    /// - Returns: The messages, in the order the client received them.
    /// - Throws: ``ScriptError`` when the session reports an error or 120 frames aren't played within 600
    ///   host frames, or the error from creating the session.
    public static func encounterDatagrams(assets: GameAssets) throws -> [ChannelMessage] {
        var session = try retailSession(assets: assets)
        session.recordsServerDatagrams = true
        _ = try playEncounter(&session)
        return session.takeServerDatagrams()
    }

    /// Plays the encounter's 120 ticks on a session and returns their table.
    ///
    /// Each tick's row is the player's state before that tick's host frame runs. Frames spent signing on add
    /// no rows.
    ///
    /// - Parameter session: A session that has just started its level.
    /// - Returns: The table: a header line, then one row for each tick.
    /// - Throws: ``ScriptError`` when the session reports an error or 120 ticks aren't played within 600 host
    ///   frames.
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
