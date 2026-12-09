// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeAssets
import QuakeFoundation
import QuakeNetworking
import QuakeTestSupport
import QuakeVM
import Testing

@testable import QuakeClient
@testable import QuakeHost
@testable import QuakeServer

/// Two Swift hosts on one network: `host` runs a listen server and plays on it through the
/// loopback; `guest` joins over the network. Both advance one 1/60 second frame per tick.
struct NetworkPeers {
    static let frameDuration: Float = 1.0 / 60
    var host: GameSession
    var guest: GameSession
    var hostConsole = ""
    var guestConsole = ""
    let isRealNetwork: Bool

    init(assets: GameAssets, network: any DatagramNetwork) throws {
        isRealNetwork = network is UDPTransport
        host = try GameSession(assets: assets, transport: network)
        guest = try GameSession(assets: assets, transport: network)
        for session in [\NetworkPeers.host, \.guest] {
            self[keyPath: session].start(scripts: ScriptedPlay.PackScriptsOnly(files: assets.files))
        }
        host.enqueue("name host\n")
        guest.enqueue("name guest\n")
        tick()
    }

    mutating func tick() {
        // UDP packets arrive on another thread; give them a moment as real frames would.
        if isRealNetwork { Thread.sleep(forTimeInterval: 0.001) }
        hostConsole += host.advance(by: Self.frameDuration)?.consoleOutput ?? ""
        guestConsole += guest.advance(by: Self.frameDuration)?.consoleOutput ?? ""
        hostConsole += host.takeConsoleOutput()
        guestConsole += guest.takeConsoleOutput()
    }

    /// Ticks until `condition` holds, for at most `limit` frames. Real UDP runs on the wall clock
    /// while frames run as fast as they can, so there it also allows up to 20 seconds of real time.
    mutating func run(limit: Int = 900, until condition: (Self) -> Bool) throws {
        let deadline = Date.now.addingTimeInterval(isRealNetwork ? 20 : 0)
        var frames = 0
        while !condition(self) && (frames < limit || Date.now < deadline) {
            tick()
            frames += 1
        }
        try #require(
            condition(self),
            """
            host sign-on \(host.client.signOn), guest sign-on \(guest.client.signOn), spawned \(spawnedPlayers)
            host: \(hostConsole)
            guest: \(guestConsole)
            """)
    }

    var server: GameServer? { host.server }

    /// The players the server has in the game (spawned), by name.
    var spawnedPlayers: [String] {
        server?.runtime.clients.filter(\.isSpawned).map(\.name) ?? []
    }

    var bothInGame: Bool {
        host.client.isSignedOn && guest.client.isSignedOn && spawnedPlayers.count == 2
    }

    /// The recent lines `client`'s console shows, server prints included.
    static func printed(_ client: GameClient) -> String { client.state.printedText.joined() }

    /// What `client` shows on its scoreboard.
    static func scores(_ client: GameClient) -> [PlayerScore] { client.hudState().scores }
}

@Suite("Multiplayer", .tags(.retailData), .enabled(if: RetailData.isAvailable))
struct MultiplayerTests {
    @Test(
        "Two-client co-op: join, chat, change level, leave and come back (T9.4)",
        arguments: [false, true])
    func cooperative(overUDP: Bool) throws {
        let assets = try GameAssets(directory: try #require(RetailData.directory))
        let network: any DatagramNetwork = overUDP ? UDPTransport() : SimulatedNetwork()
        var peers = try NetworkPeers(assets: assets, network: network)
        // A port of its own, so a real server on 26000 does not get in the way.
        let port = overUDP ? Int.random(in: 40_000...49_000) : 26000
        peers.host.enqueue("port \(port)\nmaxplayers 2\ncoop 1\nmap e1m1\n")
        try peers.run { $0.host.client.isSignedOn }
        #expect(peers.hostConsole.contains("UDP Initialized"))
        peers.guest.enqueue("port \(port)\nconnect 127.0.0.1\n")
        try peers.run { $0.bothInGame }
        #expect(peers.guestConsole.contains("Connection accepted"))
        #expect(peers.spawnedPlayers == ["host", "guest"])
        #expect(NetworkPeers.scores(peers.guest.client).prefix(2).map(\.name) == ["host", "guest"])
        #expect(peers.guest.client.source == .remoteServer)
        let server = try #require(peers.server)
        #expect(server.status(of: EntityID(2)).health == 100)
        #expect(peers.host.client.hudState().gameType == 0)  // Co-op.

        // Chat reaches every player.
        peers.guest.enqueue("say hello there\n")
        try peers.run { NetworkPeers.printed($0.host.client).contains("guest: hello there") }
        try peers.run { NetworkPeers.printed($0.guest.client).contains("guest: hello there") }

        // The guest walks; the server moves its player.
        let start = server.status(of: EntityID(2)).origin
        peers.guest.enqueue("+forward\n")
        try peers.run { $0.server.map { $0.status(of: EntityID(2)).origin != start } ?? false }
        peers.guest.enqueue("-forward\n")

        // A level change keeps both players: the guest is told to reconnect and signs on again.
        peers.host.enqueue("changelevel e1m2\n")
        try peers.run { $0.server?.levelName == "e1m2" && !$0.guest.client.isSignedOn }
        try peers.run { $0.bothInGame }
        #expect(peers.guest.client.world?.levelName == "Castle of the Damned")

        // The guest leaves; its row on the host's scoreboard empties; then it comes back.
        peers.guest.enqueue("disconnect\n")
        try peers.run { $0.hostConsole.contains("Client guest removed") && $0.spawnedPlayers == ["host"] }
        try peers.run { NetworkPeers.scores($0.host.client)[1].name.isEmpty }
        peers.guest.enqueue("port \(port)\nconnect 127.0.0.1\n")
        try peers.run { $0.bothInGame }
        #expect(peers.host.lastError == nil && peers.guest.lastError == nil)
        peers.host.enqueue("save s0\n")
        try peers.run(limit: 5) { $0.hostConsole.contains("Can't save multiplayer games.") }
    }

    @Test("Deathmatch: a frag, the scoreboards, a respawn, and the server leaving (T9.4)")
    func deathmatch() throws {
        let assets = try GameAssets(directory: try #require(RetailData.directory))
        var peers = try NetworkPeers(assets: assets, network: SimulatedNetwork())
        peers.host.enqueue("maxplayers 2\nmap dm1\n")
        try peers.run { $0.host.client.isSignedOn }
        #expect(peers.host.client.hudState().gameType == 1)  // `maxplayers 2` turns deathmatch on.
        peers.guest.enqueue("connect 127.0.0.1\n")
        try peers.run { $0.bothInGame }
        for _ in 0..<10 { peers.tick() }

        // Put the guest just in front of the host, nearly dead, and fire the shotgun.
        var server = try #require(peers.host.game.server)
        let fields = server.runtime.fields
        let hunter = server.status(of: EntityID(1)).origin
        let yaw = server.machine.entities[EntityID(1), fields.angles].y * .pi / 180
        let target = hunter + SIMD3(cos(yaw), sin(yaw), 0) * 56
        server.machine.entities[EntityID(2), fields.origin] = target
        server.machine.entities[EntityID(2), fields.health] = 1
        server.machine.entities[EntityID(2), fields.armorValue] = 0
        try server.runtime.link(EntityID(2), touchingTriggers: false, machine: &server.machine)
        peers.host.game.server = server
        peers.host.viewAngles = SIMD3(0, yaw * 180 / .pi, 0)
        peers.host.enqueue("+attack\n")
        try peers.run(limit: 60) { $0.server?.status(of: EntityID(2)).health ?? 1 <= 0 }
        peers.host.enqueue("-attack\n")
        #expect(try #require(peers.server).machine.entities[EntityID(1), fields.frags] == 1)
        try peers.run { NetworkPeers.scores($0.guest.client)[0].frags == 1 }
        #expect(NetworkPeers.scores(peers.host.client)[0].frags == 1)
        #expect(NetworkPeers.printed(peers.guest.client).contains("guest"))  // The obituary.

        // The dead guest presses jump once the body has settled, and respawns.
        for _ in 0..<120 { peers.tick() }
        peers.guest.enqueue("+jump\n")
        try peers.run(limit: 120) { $0.server?.status(of: EntityID(2)).health == 100 }
        peers.guest.enqueue("-jump\n")

        // `map` on the host ends this game: the guest hears the server leave.
        peers.host.enqueue("map dm2\n")
        try peers.run { $0.guestConsole.contains("Server disconnected") && $0.guest.client.signOn == 0 }
        try peers.run { $0.host.client.isSignedOn }
        #expect(peers.server?.levelName == "dm2")
        #expect(peers.spawnedPlayers == ["host"])
    }
}
