// SPDX-License-Identifier: GPL-2.0-or-later
// The driver of Reference/capture.c's `campaign` mode (campaign, campaign_row, campaign_frames), run on the Swift
// session so the two engines can be compared row by row.
import QuakeAssets
import QuakeClient
import QuakeFoundation
import QuakeNetworking
import QuakeServer
import QuakeVM

extension ScriptedPlay {
    /// Plays one level's campaign checkpoint and returns its table.
    ///
    /// This is `Reference/capture.c`'s `campaign` mode: sign on, god mode, ten frames to settle, then the
    /// player is put in each `trigger_secret`, each `item_sigil` and the first `trigger_changelevel` in
    /// edict order for 20 frames apiece, and fire is pressed twice through the intermission that follows.
    /// There is one row after each step. A target that is already gone gets a `gone` row instead of a
    /// `touch` row, and the run stops visiting targets once an intermission begins.
    ///
    /// ```swift
    /// let table = try ScriptedPlay.campaign(assets: assets, map: "e1m1") { step, frame in
    ///     // Draw `frame` for the checkpoint called `step`.
    /// }
    /// ```
    ///
    /// - Parameters:
    ///   - assets: The retail game's data.
    ///   - map: The name of the level to play, such as `e1m1`.
    ///   - observe: A closure called after every row with the step's name (`start`, `touch`, `gone` or
    ///     `exit`) and the latest render frame, or `nil` when there isn't one. Errors it throws are
    ///     ignored. The default does nothing.
    /// - Returns: The table: a header line and one tab-separated row for each step.
    /// - Throws: ``ScriptError`` when the session doesn't sign on within 600 frames or reports an error
    ///   (the message then starts with the rows reached so far), or the error from creating the session.
    public static func campaign(
        assets: GameAssets, map: String, observe: (_ step: String, _ frame: RenderFrame?) throws -> Void = { _, _ in }
    ) throws -> String {
        try playCampaign(assets: assets, map: map, recordsDatagrams: false, observe: observe).table
    }

    /// Plays one level's campaign checkpoint and returns its table with every message the server delivered to
    /// its local client.
    ///
    /// The run is the same as ``campaign(assets:map:observe:)``'s. The messages are for the wire golden
    /// (`QuakeHostTests/Fixtures/wire-golden.tsv`), which holds a digest of each level's messages; one run
    /// checks both the table and the digest.
    ///
    /// ```swift
    /// let recording = try ScriptedPlay.campaignRecording(assets: assets, map: "e1m1")
    /// let line = WireGolden.line(name: "campaign/id1/e1m1", datagrams: recording.datagrams)
    /// ```
    ///
    /// - Parameters:
    ///   - assets: The retail game's data.
    ///   - map: The name of the level to play, such as `e1m1`.
    /// - Returns: The table, as ``campaign(assets:map:observe:)`` returns it, and the messages in the order
    ///   the client received them.
    /// - Throws: ``ScriptError`` when the session doesn't sign on within 600 frames or reports an error, or
    ///   the error from creating the session.
    public static func campaignRecording(
        assets: GameAssets, map: String
    ) throws -> (table: String, datagrams: [ChannelMessage]) {
        var run = try playCampaign(assets: assets, map: map, recordsDatagrams: true) { _, _ in }
        return (run.table, run.session.takeServerDatagrams())
    }

    /// Plays one level's campaign checkpoint and returns the finished run.
    ///
    /// ``campaign(assets:map:observe:)`` and ``campaignRecording(assets:map:)`` both call this. The first
    /// describes the steps.
    ///
    /// - Parameters:
    ///   - assets: The retail game's data.
    ///   - map: The name of the level to play, such as `e1m1`.
    ///   - recordsDatagrams: Whether the session keeps every message the server delivers to its client, from
    ///     sign-on to the last step.
    ///   - observe: A closure called after every row with the step's name and the latest render frame, or
    ///     `nil` when there isn't one. Errors it throws are ignored.
    /// - Returns: The run, which holds the finished table and the session that played it.
    /// - Throws: ``ScriptError`` when the session doesn't sign on within 600 frames or reports an error, or
    ///   the error from creating the session.
    private static func playCampaign(
        assets: GameAssets, map: String, recordsDatagrams: Bool,
        observe: (_ step: String, _ frame: RenderFrame?) throws -> Void
    ) throws -> CampaignRun {
        var run = CampaignRun(session: try GameSession(assets: assets))
        run.session.recordsServerDatagrams = recordsDatagrams
        run.session.start(scripts: PackScriptsOnly(files: assets.files), launchArguments: ["+map", map])
        try run.signOn()
        run.session.enqueue("god\n")
        try run.frames(10)
        run.addRow("start", 0, observe: observe)
        for target in run.targets() {
            if run.intermission != 0 { break }
            guard run.session.server?.isFree(target) == false else {
                run.addRow("gone", target.index, observe: observe)
                continue
            }
            try run.session.changeServer { (server: inout GameServer) throws(VirtualMachineError) in
                try server.move(EntityID(1), toCentreOf: target)
            }
            try run.frames(20)
            run.addRow("touch", target.index, observe: observe)
        }
        for _ in 0..<2 where run.intermission != 0 {
            try run.frames(330)
            run.session.enqueue("+attack\n")
            try run.frames(10)
            run.session.enqueue("-attack\n")
            try run.frames(60)
            run.addRow("exit", 0, observe: observe)
        }
        return run
    }
}

/// One level's campaign checkpoint in progress: the session and the rows so far.
///
/// `ScriptedPlay.playCampaign` makes one for each run, drives its session with `frames(_:)` and adds a row to
/// ``table`` after each step. It returns the finished run, so that its callers can take the table and the
/// messages the session recorded.
private struct CampaignRun {
    /// The table's first line: the column names, tab-separated.
    static let header = "step\tentity\tclassname\tsecrets\ttotal\tserverflags\tintermission\tmap\thealth\titems\n"
    /// capture.c gives sign-on ten seconds.
    static let signOnFrames = 600
    /// The C harness keeps at most 64 targets.
    static let targetLimit = 64

    /// The session that plays the level.
    var session: GameSession

    /// The header and every row added so far.
    var table = header

    /// A Boolean value that indicates whether the client is signed on and the server is running.
    var isSignedOn: Bool { session.client.isSignedOn && session.server != nil }
    /// `cl.intermission`: 0, or the kind of intermission.
    var intermission: Int { session.client.hudState().intermission?.rawValue ?? 0 }

    /// Runs host frames at 60 a second, as `campaign_frames` does.
    ///
    /// A level that stops reports the rows it reached: the error's message is the table so far followed
    /// by the session's error.
    ///
    /// - Parameter count: The number of frames to run.
    /// - Throws: ``ScriptedPlay/ScriptError`` when the session reports an error.
    mutating func frames(_ count: Int) throws {
        for _ in 0..<count {
            session.advance(by: ScriptedPlay.frameDuration)
            if let error = session.lastError { throw ScriptedPlay.ScriptError(table + error) }
        }
    }

    /// Runs frames until the client is signed on, for at most ``signOnFrames`` frames.
    ///
    /// - Throws: ``ScriptedPlay/ScriptError`` when the client doesn't sign on in time or the session
    ///   reports an error.
    mutating func signOn() throws {
        for _ in 0..<Self.signOnFrames where !isSignedOn { try frames(1) }
        guard isSignedOn else { throw ScriptedPlay.ScriptError("Campaign signon failed") }
    }

    /// Returns every secret, every rune and the first exit, in edict order.
    ///
    /// - Returns: The entities to visit, at most ``targetLimit`` of them; empty when no server is running.
    func targets() -> [EntityID] {
        guard let server = session.server else { return [] }
        let found = ["trigger_secret", "item_sigil"].flatMap { server.entities(classNamed: $0) }
        let exit = server.entities(classNamed: "trigger_changelevel").prefix(1)
        return Array((found + exit).prefix(Self.targetLimit))
    }

    /// Adds a row to the table, as `campaign_row` does, and passes the latest frame to `observe`.
    ///
    /// The columns are the step, the entity, its class name, the secrets found, the secrets in the level,
    /// `serverflags`, the intermission, the level and the player's health and items. The class name is empty
    /// for entity 0 or an entity that is free. Nothing is added when no server is running.
    ///
    /// - Parameters:
    ///   - step: The step's name, written in the first column.
    ///   - entity: The entity the step concerns, or 0 for none.
    ///   - observe: Called with `step` and the session's latest render frame after the row is added.
    mutating func addRow(_ step: String, _ entity: Int, observe: (String, RenderFrame?) throws -> Void) {
        guard let server = session.server else { return }
        let target = EntityID(entity)
        let name = entity > 0 && !server.isFree(target) ? server.className(of: target) : ""
        let player = server.status(of: EntityID(1))
        let globals = ["found_secrets", "total_secrets", "serverflags"].map {
            String(Int32(saturating: server.globalNumber(named: $0)))
        }
        let state = [
            String(intermission), server.levelName, String(Int32(saturating: player.health)),
            String(Int32(saturating: player.items)),
        ]
        table += ([step, String(entity), name] + globals + state).joined(separator: "\t") + "\n"
        try? observe(step, session.latestRenderFrame)
    }
}
