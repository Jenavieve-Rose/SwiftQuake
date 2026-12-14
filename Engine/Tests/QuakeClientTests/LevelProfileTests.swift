// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeFoundation
import Testing

@testable import QuakeClient

/// The profile a local server chose belongs to its own level, not to whatever the client connects to next.
@Suite("Level profile")
struct LevelProfileTests {
    @Test("A local connection keeps the server's profile")
    func localKeepsIt() throws {
        var client = GameClient(assets: try ClientFixture().assets, source: .localServer)
        client.levelProfile = .extended
        client.connect(to: .localServer)
        #expect(client.levelProfile == .extended)
    }

    @Test(
        "A demo or a remote server starts without one",
        arguments: [GameClient.MessageSource.demo, .timedemo, .remoteServer])
    func othersClearIt(source: GameClient.MessageSource) throws {
        var client = GameClient(assets: try ClientFixture().assets, source: .localServer)
        client.levelProfile = .extended
        client.connect(to: source)
        #expect(client.levelProfile == nil)
    }
}
