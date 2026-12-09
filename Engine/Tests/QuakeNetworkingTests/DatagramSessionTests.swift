// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeNetworking
import Testing

/// A listener and a connector on one network, polled as host frames poll them.
private struct Handshake {
    let network: any DatagramNetwork
    let listener: DatagramListener
    var time = 0.0
    var server: [DatagramConnection] = []
    var maximumPlayers = 4

    init(network: any DatagramNetwork, port: UInt16 = 0) throws {
        self.network = network
        listener = try DatagramListener(network: network, port: port)
    }

    var advertisement: ServerAdvertisement {
        ServerAdvertisement(
            address: "127.0.0.1", hostName: "UNNAMED", levelName: "start", maximumPlayers: maximumPlayers,
            rules: [("sv_gravity", "800"), ("teamplay", "0")],
            connections: server.map { ($0.peer, $0.localPort, $0.connectTime) })
    }

    /// Waits on real time only for UDP, whose packets arrive on another thread.
    mutating func tick() {
        if network is UDPTransport { Thread.sleep(forTimeInterval: 0.002) }
        time += 0.01
        if case .accepted(let connection)? = listener.checkNewConnections(at: time, server: advertisement) {
            server.append(connection)
        }
    }

    mutating func connect(port: UInt16? = nil) throws -> DatagramConnection {
        let address = NetworkAddress(host: "127.0.0.1", port: port ?? listener.port)
        var connector = try DatagramConnector(server: address, network: network, at: time)
        for _ in 0..<2000 {
            tick()
            switch connector.poll(at: time) {
            case .connected(let connection): return connection
            case .failed(let reason): throw NetworkFailure(reason)
            case .waiting: continue
            }
        }
        throw NetworkFailure("timed out")
    }

    /// Reads `connection` until a message arrives, while `sender` reads the acknowledgements.
    mutating func read(_ connection: inout DatagramConnection, from sender: inout DatagramConnection) -> ChannelMessage?
    {
        for _ in 0..<2000 {
            tick()
            _ = sender.receive(at: time)
            if case .message(let message) = connection.receive(at: time) { return message }
        }
        return nil
    }
}

@Suite("Datagram sessions")
struct DatagramSessionTests {
    static func transports() -> [any DatagramNetwork] { [SimulatedNetwork(), UDPTransport()] }

    @Test("A client joins on a port of its own and both ends exchange messages", arguments: transports())
    func joinAndTalk(network: any DatagramNetwork) throws {
        var session = try Handshake(network: network)
        defer { session.listener.close() }
        var client = try session.connect()
        #expect(session.server.count == 1)
        #expect(client.peer.port == session.server[0].localPort && client.peer.port != session.listener.port)
        var server = session.server[0]
        let signOn = [UInt8](repeating: 5, count: 2500)  // Three fragments.
        try server.sendReliable(signOn, at: session.time)
        let reliable = session.read(&client, from: &server)
        #expect(reliable == ChannelMessage(isReliable: true, bytes: signOn))
        try client.sendUnreliable([16, 1])
        let unreliable = session.read(&server, from: &client)
        session.tick()
        _ = server.receive(at: session.time)
        #expect(unreliable == ChannelMessage(isReliable: false, bytes: [16, 1]))
        let isAcknowledged = server.canSendReliable(at: session.time)
        #expect(isAcknowledged)
        client.close()
        server.close()
        let afterClose = client.receive(at: session.time)
        #expect(afterClose == .closed)
    }

    @Test("Closing frees the ports for a new server (clean shutdown)")
    func cleanShutdown() throws {
        let network = UDPTransport()
        let first = try DatagramListener(network: network, port: 0)
        let port = first.port
        first.close()
        let second = try DatagramListener(network: network, port: port)
        #expect(second.port == port)
        second.close()
    }

    @Test("The server answers info, player and rule requests")
    func serverInformation() throws {
        let network = SimulatedNetwork()
        var session = try Handshake(network: network)
        session.maximumPlayers = 8
        let probe = try network.openSocket(port: 0)
        let server = NetworkAddress(host: network.host, port: session.listener.port)
        func ask(_ request: ControlMessage) -> ControlMessage? {
            probe.send(Datagram.control(request).encoded, to: server)
            session.tick()
            guard let packet = probe.receive(), case .control(let reply)? = try? Datagram(decoding: packet.bytes) else {
                return nil
            }
            return reply
        }
        guard case .serverInfo(let info)? = ask(.serverInfoRequest(game: "QUAKE", version: 3)) else {
            Issue.record("no server info")
            return
        }
        #expect(info.levelName == "start" && info.maximumPlayers == 8 && info.address == "127.0.0.1:\(server.port)")
        #expect(ask(.ruleInfoRequest(previous: "")) == .ruleInfo(name: "sv_gravity", value: "800"))
        #expect(ask(.ruleInfoRequest(previous: "teamplay")) == .ruleInfoEnd)
        #expect(ask(.connectRequest(game: "QUAKE", version: 2)) == .reject(reason: "Incompatible version.\n"))
    }

    @Test("A full server refuses, and a repeated request is answered with the same port")
    func admission() throws {
        var session = try Handshake(network: SimulatedNetwork())
        session.maximumPlayers = 1
        _ = try session.connect()
        var refused: NetworkFailure?
        do { _ = try session.connect() } catch { refused = error as? NetworkFailure }
        #expect(refused == NetworkFailure("Server is full.\n"))

        let probe = try session.network.openSocket(port: 0)
        let server = NetworkAddress(host: "127.0.0.1", port: session.listener.port)
        session.maximumPlayers = 4
        let request = Datagram.control(.connectRequest(game: "QUAKE", version: 3)).encoded
        probe.send(request, to: server)
        session.tick()
        let first = probe.receive()
        probe.send(request, to: server)
        session.tick()
        #expect(probe.receive() == first)
        #expect(session.server.count == 2)
        // Past the duplicate window the request means the player is back after a crash.
        session.time += DatagramListener.duplicateWindow
        probe.send(request, to: server)
        let event = session.listener.checkNewConnections(at: session.time, server: session.advertisement)
        guard case .peerReturned(let address)? = event else {
            Issue.record("expected the peer back")
            return
        }
        #expect(address.port == probe.localPort)
    }

    @Test("Nobody listening: three tries, then No Response")
    func noResponse() throws {
        let network = SimulatedNetwork()
        var connector = try DatagramConnector(
            server: NetworkAddress(host: network.host, port: 26000), network: network, at: 0)
        var outputs: [String] = []
        var time = 0.0
        while true {
            time += 0.5
            switch connector.poll(at: time) {
            case .waiting(let output): if !output.isEmpty { outputs.append(output) }
            case .failed(let reason):
                #expect(reason == "No Response" && outputs == ["still trying...\n", "still trying...\n"])
                #expect(time == 7.5)
                return
            case .connected:
                Issue.record("connected to nobody")
                return
            }
        }
    }

    @Test("A silent connection closes after net_messagetimeout")
    func timeout() throws {
        var session = try Handshake(network: SimulatedNetwork())
        var client = try session.connect()
        let quiet = client.receive(at: session.time + DatagramConnection.messageTimeout)
        let silent = client.receive(at: session.time + DatagramConnection.messageTimeout + 0.1)
        #expect(quiet == .idle && silent == .closed)
        #expect(throws: ChannelError.closed) {
            var copy = client
            try copy.sendUnreliable([1])
        }
    }

    @Test("Host names resolve to IPv4 with an optional port")
    func addresses() {
        #expect(NetworkAddress(resolving: "127.0.0.1") == NetworkAddress(host: "127.0.0.1", port: 26000))
        #expect(NetworkAddress(resolving: "localhost:26001") == NetworkAddress(host: "127.0.0.1", port: 26001))
        #expect(NetworkAddress(resolving: "127.0.0.1:0") == nil)
        #expect(NetworkAddress(resolving: "host.invalid") == nil)
    }
}
