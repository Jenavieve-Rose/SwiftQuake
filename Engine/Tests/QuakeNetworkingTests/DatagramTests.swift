// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeFoundation
import QuakeNetworking
import Testing

@Suite("Datagram codec")
struct DatagramTests {
    /// `wire.tsv`: the seven packets WinQuake's reference build writes, name and hex bytes.
    static func fixtures() throws -> [String: [UInt8]] {
        let url = try #require(Bundle.module.url(forResource: "wire", withExtension: "tsv", subdirectory: "Fixtures"))
        var packets: [String: [UInt8]] = [:]
        for line in try String(contentsOf: url, encoding: .utf8).split(separator: "\n") {
            let columns = line.split(separator: "\t")
            let hex = Array(columns[1].utf8)
            packets[String(columns[0])] = stride(from: 0, to: hex.count, by: 2).map {
                UInt8(String(decoding: hex[$0..<$0 + 2], as: UTF8.self), radix: 16) ?? 0
            }
        }
        return packets
    }

    /// The packets the C capture built, as Swift values.
    static let expected: [String: Datagram] = [
        "connect": .control(.connectRequest(game: "QUAKE", version: 3)),
        "accept": .control(.accept(port: 26001)),
        "reject": .control(.reject(reason: "Server is full.")),
        "reliable": .reliable(sequence: 0x0102_0304, isEndOfMessage: false, payload: [4, 15, 0, 0, 0]),
        "final": .reliable(sequence: 0x0102_0305, isEndOfMessage: true, payload: [1]),
        "ack": .acknowledgement(sequence: 0x0102_0305),
        "unreliable": .unreliable(sequence: 0xffff_ffff, payload: [0x9d, 0xff, 0xc0]),
    ]

    @Test("The seven packet fixtures encode and decode byte for byte (T9.1)")
    func sevenFixtures() throws {
        let packets = try Self.fixtures()
        #expect(packets.count == 7)
        for (name, datagram) in Self.expected {
            let bytes = try #require(packets[name], "\(name) is missing from wire.tsv")
            #expect(datagram.encoded == bytes, "\(name) encodes differently")
            #expect(try Datagram(decoding: bytes) == datagram, "\(name) decodes differently")
        }
    }

    @Test("Unreliable payloads are protocol 15 fields")
    func unreliablePayload() throws {
        guard case .unreliable(_, let payload) = Self.expected["unreliable"] else { return }
        var reader = NetworkMessageReader(payload)
        #expect(try reader.readCoordinate() == -12.375)
        #expect(try reader.readAngle() == -90)  // 270 degrees, as a signed byte.
    }

    @Test(
        "Every control message survives a round trip",
        arguments: [
            ControlMessage.serverInfoRequest(game: "QUAKE", version: 3), .playerInfoRequest(player: 2),
            .ruleInfoRequest(previous: "sv_gravity"),
            .serverInfo(
                ServerDescription(
                    address: "192.168.1.4:26000", hostName: "UNNAMED", levelName: "e1m1", playerCount: 1,
                    maximumPlayers: 4)),
            .playerInfo(
                PlayerDescription(
                    number: 0, name: "player", colors: 0x4f, frags: -1, connectedTime: 30, address: "10.0.0.2:52000")),
            .ruleInfo(name: "sv_maxspeed", value: "320"), .ruleInfoEnd,
        ])
    func controlRoundTrip(message: ControlMessage) throws {
        let datagram = Datagram.control(message)
        #expect(try Datagram(decoding: datagram.encoded) == datagram)
    }

    @Test("Malformed packets are refused")
    func malformed() {
        #expect(throws: MalformedDatagram.tooShort) { try Datagram(decoding: [0, 1]) }
        #expect(throws: MalformedDatagram.lengthMismatch) { try Datagram(decoding: [0, 0x10, 0, 9, 0, 0, 0, 0]) }
        #expect(throws: MalformedDatagram.unknownKind) { try Datagram(decoding: [0, 0, 0, 8, 0, 0, 0, 0]) }
        #expect(throws: MalformedDatagram.malformedControl) { try Datagram(decoding: [0x80, 0, 0, 6, 0x81, 1]) }
        #expect(throws: MalformedDatagram.unknownKind) { try Datagram(decoding: [0x80, 0, 0, 5, 0x7f]) }
    }
}
