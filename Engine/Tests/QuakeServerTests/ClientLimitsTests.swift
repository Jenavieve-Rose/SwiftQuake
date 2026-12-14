// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeFoundation
import QuakeTestSupport
import Testing

@testable import QuakeServer

/// The limits vkQuake gives a protocol 15 client under the extended profile (`SV_SendServerinfo`).
@Suite("Client limits")
struct ClientLimitsTests {
    @Test("A protocol 15 client takes 256 models and sounds, 600 entities and 8,192-byte messages")
    func protocolFifteen() {
        let local = ClientLimits.protocolFifteen(isLocal: true)
        #expect(local.models == 256 && local.sounds == 256 && local.entities == 600)
        #expect(local.reliableMessage == 8192 && local.unreliableMessage == 8192)
        #expect(ClientLimits.protocolFifteen(isLocal: false).unreliableMessage == 1024)
    }

    @Test("An oversized server info halves the sounds first, then the longer list, down to 64 models")
    func shrinking() {
        var limits = ClientLimits.protocolFifteen(isLocal: true)
        var steps: [[Int]] = []
        while limits.shrinkPrecaches() { steps.append([limits.models, limits.sounds]) }
        #expect(steps == [[256, 128], [128, 128], [128, 64], [64, 64]])
    }

    @Test(
        "A local player gets the local datagram limit from the first level on", .tags(.retailData),
        .enabled(if: RetailData.isAvailable))
    func firstLevelIsLocal() throws {
        var level = try RetailServer(profile: .extended)
        try level.frame()
        #expect(level.server.runtime.clients[0].limits == .protocolFifteen(isLocal: true))
    }
}
