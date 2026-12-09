// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeFoundation
import QuakeNetworking
import QuakeTestSupport
import QuakeVM
import Testing

@testable import QuakeServer

@Suite("Game server")
struct GameServerTests {
    @Test("e1m1 spawns and a client signs on", .tags(.retailData), .enabled(if: RetailData.isAvailable))
    func signOn() throws {
        var level = try RetailServer()
        try level.signOn()
        #expect(level.received.contains { !$0.isReliable })
        let player = EntityID(1)
        let health = try level.program.field("health", as: Float.self)
        #expect(level.server.machine.entities[player, health] == 100)
    }

    /// What the server prints for each kind of bad or final client message before dropping it.
    static let badMessages: [(bytes: [UInt8], message: String)] = [
        ([ClientCommand.move.rawValue, 0, 0], "SV_ReadClientMessage: badread\n"),
        ([200], "SV_ReadClientMessage: unknown command char\n"),
        ([ClientCommand.bad.rawValue], "SV_ReadClientMessage: unknown command char\n"),
        ([ClientCommand.disconnect.rawValue], ""),
    ]

    @Test(
        "A truncated, unknown or disconnecting message drops the client", .tags(.retailData),
        .enabled(if: RetailData.isAvailable), arguments: 0..<4)
    func badClientMessage(case index: Int) throws {
        let (bytes, message) = Self.badMessages[index]
        var level = try RetailServer()
        try level.signOn()
        _ = level.server.takeConsoleOutput()
        level.network.loopback?.sendUnreliable(bytes, from: .client)
        try level.frame()
        #expect(!level.server.runtime.clients[0].isActive)
        #expect(level.server.takeConsoleOutput() == message + "Client player removed\n")
    }
}
