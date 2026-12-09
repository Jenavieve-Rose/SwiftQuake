// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeAssets
import QuakeNetworking
import QuakeTestSupport
import Testing

@testable import QuakeClient
@testable import QuakeHost
@testable import QuakeServer

@Suite("Network lifecycle", .tags(.retailData), .enabled(if: RetailData.isAvailable))
struct NetworkLifecycleTests {
    /// Starts a listening host on `port` and brings the guest into its game.
    private static func join(_ peers: inout NetworkPeers, port: Int) throws {
        if peers.server == nil {
            peers.host.enqueue("port \(port)\nmaxplayers 2\ncoop 1\nmap e1m1\n")
            try peers.run { $0.host.client.isSignedOn }
        }
        peers.guest.enqueue("port \(port)\nconnect 127.0.0.1\n")
        try peers.run { $0.bothInGame }
    }

    @Test("Connections close on every exit path: Host_Error, leaving, quitting (A9.2)")
    func exitPaths() throws {
        let assets = try GameAssets(directory: try #require(RetailData.directory))
        let network = UDPTransport()
        var peers = try NetworkPeers(assets: assets, network: network)
        let port = Int.random(in: 40_000...49_000)
        try Self.join(&peers, port: port)

        // Host_Error on the host ends its server, and the guest is told.
        peers.host.enqueue("map nosuchmap\n")
        try peers.run { $0.guestConsole.contains("Server disconnected") && $0.guest.client.signOn == 0 }
        #expect(peers.server == nil)

        // The guest quitting is a goodbye the server hears at once, not a timeout.
        try Self.join(&peers, port: port)
        peers.guest.shutDown()
        try peers.run(limit: 30) { $0.hostConsole.contains("Client guest removed") }
        #expect(peers.spawnedPlayers == ["host"])

        // The host quitting tells the guest and closes every socket: the port is free again.
        try Self.join(&peers, port: port)
        peers.host.shutDown()
        #expect(peers.server == nil)
        try peers.run(limit: 30) { $0.guestConsole.contains("Server disconnected") }
        let reopened = try network.openSocket(port: UInt16(port))
        reopened.close()
    }

    @Test("Local play works with UDP disabled (A9.3)")
    func loopbackWithoutUDP() throws {
        let assets = try GameAssets(directory: try #require(RetailData.directory))
        var session = try GameSession(assets: assets, transport: nil)
        session.start(scripts: ScriptedPlay.PackScriptsOnly(files: assets.files))
        var console = ""
        session.enqueue("maxplayers 2\nmap e1m1\n")
        for _ in 0..<600 where !session.client.isSignedOn {
            console += session.advance(by: 1.0 / 60)?.consoleOutput ?? ""
        }
        #expect(session.client.isSignedOn)
        #expect(session.server?.maximumClients == 2)
        #expect(session.game.network.isListening == false)
        #expect(!console.contains("UDP Initialized"))

        // A network address cannot be reached; the local game ends as `CL_Connect` fails.
        session.enqueue("connect 127.0.0.1\n")
        for _ in 0..<10 { console += session.advance(by: 1.0 / 60)?.consoleOutput ?? "" }
        console += session.takeConsoleOutput()
        #expect(console.contains("CL_Connect: connect failed"))
        #expect(session.client.signOn == 0)
    }
}
