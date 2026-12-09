// SPDX-License-Identifier: GPL-2.0-or-later
// The engine's mission-pack paths outside the status bar: host_cmd.c's Host_Give_f, and sv_main.c's
// SV_WriteClientdataToMessage with cl_parse.c's CL_ParseClientdata, which send the weapon in hand as a bit number.
import Foundation
import QuakeAssets
import QuakeClient
import QuakeTestSupport
import QuakeVM
import Testing

@testable import QuakeHost
@testable import QuakeServer

@Suite("Mission-pack play", .tags(.retailData), .enabled(if: RetailData.isAvailable))
struct MissionPackPlayTests {
    static func session(_ game: String, map: String) throws -> GameSession {
        try #require(RetailData.hasMissionPack(game), "\(game) is not beside id1")
        let directory = try #require(RetailData.directory)
        let assets = try GameAssets(files: GameFileSystem(directory: directory, game: game))
        var session = try GameSession(assets: assets)
        session.start(scripts: ScriptedPlay.PackScriptsOnly(files: assets.files), launchArguments: ["+map", map])
        for _ in 0..<600 where !session.client.isSignedOn { _ = session.advance(by: 1 / 60) }
        try #require(session.client.isSignedOn)
        return session
    }

    static func run(_ session: inout GameSession, _ text: String) {
        session.enqueue(text)
        for _ in 0..<5 { _ = session.advance(by: 1 / 60) }
    }

    static func items(_ session: GameSession) throws -> Int32 {
        Int32(try #require(session.server).status(of: EntityID(1)).items)
    }

    @Test("Hipnotic's give: 9 the laser cannon, 0 Mjolnir, 6a the proximity gun, 6 the grenade launcher")
    func hipnoticGive() throws {
        var session = try Self.session("hipnotic", map: "hip1m1")
        for (command, bit) in [("give 9", Int32(1) << 23), ("give 0", 1 << 7), ("give 6a", 1 << 16), ("give 6", 16)] {
            #expect(try Self.items(session) & bit == 0, "\(command) before")
            Self.run(&session, command + "\n")
            #expect(try Self.items(session) & bit != 0, "\(command)")
        }
    }

    @Test("Rogue's give sets its own ammunition fields, and the shared count for the weapon in hand")
    func rogueGive() throws {
        var session = try Self.session("rogue", map: "r1m1")
        Self.run(&session, "give l 77\n")
        let server = try #require(session.server)
        let lava: ServerFields.Number = try server.machine.program.field("ammo_lava_nails")
        #expect(server.machine.entities[EntityID(1), lava] == 77)
        // The shotgun is in hand, so the shared nail count is left alone.
        #expect(server.machine.entities[EntityID(1), server.runtime.fields.nails] != 77)
    }

    @Test(
        "The weapon in hand crosses the wire as its bit number and comes back as the bit",
        arguments: [
            ("hipnotic", "hip1m1", Int32(1) << 23), ("hipnotic", "hip1m1", 1 << 7), ("rogue", "r1m1", 4096),
            ("rogue", "r1m1", 1 << 16),
        ])
    func weaponByte(game: String, map: String, weapon: Int32) throws {
        var session = try Self.session(game, map: map)
        try session.changeServer { (server: inout GameServer) throws(VirtualMachineError) in
            server.machine.entities[EntityID(1), server.runtime.fields.weapon] = Float(weapon)
        }
        for _ in 0..<5 { _ = session.advance(by: 1 / 60) }
        #expect(session.latestRenderFrame?.hud.stats[.activeWeapon] == Int(weapon))
    }
}
