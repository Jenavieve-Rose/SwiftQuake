// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeAssets
import QuakeClient
import QuakeFoundation
import QuakeTestSupport
import QuakeVM
import Testing

@testable import QuakeHost
@testable import QuakeServer

/// T6.4–T6.6: local play on retail `e1m1` matches the C engine, frame by frame, from captures
/// that `Reference/capture.c` made in `encounter` mode (`Reference/verify_encounter.py` re-runs them).
@Suite("Scripted play", .tags(.retailData, .parity), .enabled(if: RetailData.isAvailable))
struct ScriptedPlayTests {
    static func fixture(_ name: String) throws -> String {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "tsv", subdirectory: "Fixtures"))
        return try String(contentsOf: url, encoding: .utf8)
    }

    static func assets() throws -> GameAssets {
        try GameAssets(directory: try #require(RetailData.directory))
    }

    /// Compares two capture tables: the same rows and text fields, numbers within 1/32 unit.
    static func expectMatching(_ swift: String, _ c: String) {
        let ours = swift.split(separator: "\n")
        let theirs = c.split(separator: "\n")
        #expect(ours.count == theirs.count)
        for (line, (mine, reference)) in zip(ours, theirs).enumerated() where mine != reference {
            let cells = mine.split(separator: "\t")
            let expected = reference.split(separator: "\t")
            guard cells.count == expected.count else {
                Issue.record("line \(line + 1): \(mine) is not \(reference)")
                return
            }
            for (cell, wanted) in zip(cells, expected) where cell != wanted {
                guard let value = Double(cell), let target = Double(wanted), abs(value - target) <= 1.0 / 32 else {
                    Issue.record("line \(line + 1): \(mine) is not \(reference)")
                    return
                }
            }
        }
    }

    @Test("T6.4: a 120-tick opening run and shoot matches C within 1/32 unit")
    func encounterMatchesC() throws {
        let table = try ScriptedPlay.encounter(assets: Self.assets())
        Self.expectMatching(table, try Self.fixture("e1m1-encounter"))
    }

    @Test("T6.5 and T6.6: the scripted route presses every button, exits and arrives as in C")
    func routeMatchesC() throws {
        let legs = try ScriptedPlay.Waypoint.parse(Self.fixture("e1m1-route"))
        let record = try ScriptedPlay.route(legs, assets: Self.assets())
        let contacts = record.contacts.split(separator: "\n").map { $0.split(separator: "\t").map(String.init) }
        #expect(contacts.map(\.[0]) == ["13", "25", "63", "61", "62", "144"])
        #expect(contacts.last?[1] == "trigger_changelevel")
        #expect(record.contacts == (try Self.fixture("e1m1-contacts")))

        let last = try #require(record.table.split(separator: "\n").last).split(separator: "\t").map(String.init)
        #expect(last[5...8] == ["50", "25", "4097", "e1m2"])  // Health, shells, items, level.
        Self.expectMatching(record.table, try Self.fixture("e1m1-route-trace"))
    }

    @Test("The player dies, presses jump, and `restart` brings back e1m1 at full health")
    func dieAndRestart() throws {
        var session = try ScriptedPlay.retailSession(assets: Self.assets())
        let player = EntityID(1)
        var frames = 0
        func advance(until done: (GameSession) -> Bool) throws {
            while !done(session) {
                frames += 1
                try #require(frames < 2_000, "Timed out")
                session.advance(by: ScriptedPlay.frameDuration)
                #expect(session.lastError == nil)
            }
        }
        try advance { $0.client.isSignedOn }
        try session.damagePlayer(by: 500)
        try advance { ($0.server?.status(of: player).health ?? 1) <= 0 }
        let deathTime = try #require(session.server?.time)
        try advance { ($0.server?.time ?? 0) > deathTime + 2 }  // The death animation ends.
        session.enqueue("+jump\n")
        try advance { ($0.server?.time ?? .infinity) < deathTime }  // The level restarted.
        session.enqueue("-jump\n")
        try advance { $0.client.isSignedOn }
        let server = try #require(session.server)
        #expect(server.levelName == "e1m1")
        #expect(server.status(of: player).health == 100)
    }
}

extension GameSession {
    /// Runs QuakeC's `T_Damage` on the player with the world as attacker, as lava would.
    mutating func damagePlayer(by amount: Float) throws {
        let function = try #require(game.program.function(named: "T_Damage"))
        var server = try #require(game.server)
        server.machine.globals.setArgument(0, to: EntityID(1))
        server.machine.globals.setArgument(1, to: EntityID.world)
        server.machine.globals.setArgument(2, to: EntityID.world)
        server.machine.globals.setArgument(3, to: amount)
        try server.runtime.run(function, machine: &server.machine)
        game.server = server
    }
}
