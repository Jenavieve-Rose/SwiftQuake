// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeAssets
import QuakeFoundation
import QuakeNetworking
import QuakeServer
import QuakeTestSupport
import QuakeVM
import Testing

/// A retail level on the Swift server with one client signed on by hand, for server tests.
struct RetailServer {
    let assets: GameAssets
    let program: QuakeProgram
    var server: GameServer
    var network: ServerNetwork = {
        var network = ServerNetwork()
        network.loopback = LoopbackChannel.connect()
        return network
    }()
    /// Reliable and unreliable messages the client end has received, oldest first.
    var received: [ChannelMessage] = []

    init(level: String = "e1m1", profile: EngineProfile = .classic) throws {
        assets = try GameAssets(directory: try #require(RetailData.directory))
        let file = try assets.files.file("progs.dat")
        program = try QuakeProgram(data: file.contents, file: file.path)
        server = try GameServer(
            level: level, map: try assets.map(named: level), program: program, resources: assets,
            consoleVariables: [:], random: QuakeRandomGenerator(), profile: profile)
    }

    /// Runs one 1/60 second frame and collects what the client end received.
    mutating func frame(sending commands: [String] = [], runsWorld: Bool = true) throws {
        for command in commands {
            var message = NetworkMessageWriter()
            message.write(ClientCommand.stringCommand.rawValue)
            message.writeString(bytes: Array(command.utf8))
            try network.loopback?.sendReliable(message.bytes, from: .client)
        }
        try server.runFrame(frameTime: Double(Float(1.0 / 60)), network: &network, runsWorld: runsWorld)
        while let message = network.loopback?.receive(at: .client) { received.append(message) }
    }

    /// The sign-on exchange a WinQuake client makes, one stage per frame.
    mutating func signOn() throws {
        try frame()
        try frame(sending: ["prespawn"])
        try frame(sending: ["name \"player\"\n", "color 0 0\n", "spawn "])
        try frame(sending: ["begin"])
    }
}
