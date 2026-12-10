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
    /// The campaign checkpoint of one level, as Reference/capture.c's `campaign` mode plays it: sign on, god mode,
    /// ten frames to settle, then the player is put in each `trigger_secret`, each `item_sigil` and the first
    /// `trigger_changelevel` in edict order for 20 frames apiece, and fire is pressed twice through the
    /// intermission that follows. One row after each step; `observe` sees the latest frame after every row, so
    /// the renderers can draw each checkpoint.
    public static func campaign(
        assets: GameAssets, map: String, observe: (_ step: String, _ frame: RenderFrame?) throws -> Void = { _, _ in }
    ) throws -> String {
        try playCampaign(assets: assets, map: map, recordsDatagrams: false, observe: observe).table
    }

    /// The campaign checkpoint of `map` with every message the server delivered to its local client, for the
    /// wire golden (`QuakeHostTests/Fixtures/wire-golden.tsv`).
    public static func campaignRecording(
        assets: GameAssets, map: String
    ) throws -> (table: String, datagrams: [ChannelMessage]) {
        var run = try playCampaign(assets: assets, map: map, recordsDatagrams: true) { _, _ in }
        return (run.table, run.session.takeServerDatagrams())
    }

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
private struct CampaignRun {
    static let header = "step\tentity\tclassname\tsecrets\ttotal\tserverflags\tintermission\tmap\thealth\titems\n"
    /// capture.c gives sign-on ten seconds.
    static let signOnFrames = 600
    /// The C harness keeps at most 64 targets.
    static let targetLimit = 64

    var session: GameSession
    var table = header

    var isSignedOn: Bool { session.client.isSignedOn && session.server != nil }
    /// `cl.intermission`: 0, or the kind of intermission.
    var intermission: Int { session.client.hudState().intermission?.rawValue ?? 0 }

    /// `campaign_frames`: host frames at 60 a second. A level that stops reports the rows it reached.
    mutating func frames(_ count: Int) throws {
        for _ in 0..<count {
            session.advance(by: ScriptedPlay.frameDuration)
            if let error = session.lastError { throw ScriptedPlay.ScriptError(table + error) }
        }
    }

    mutating func signOn() throws {
        for _ in 0..<Self.signOnFrames where !isSignedOn { try frames(1) }
        guard isSignedOn else { throw ScriptedPlay.ScriptError("Campaign signon failed") }
    }

    /// Every secret, every rune and the first exit, in edict order.
    func targets() -> [EntityID] {
        guard let server = session.server else { return [] }
        let found = ["trigger_secret", "item_sigil"].flatMap { server.entities(classNamed: $0) }
        let exit = server.entities(classNamed: "trigger_changelevel").prefix(1)
        return Array((found + exit).prefix(Self.targetLimit))
    }

    /// `campaign_row`: the step, the entity, the secrets, `serverflags`, the intermission, the level and the
    /// player's health and items.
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
