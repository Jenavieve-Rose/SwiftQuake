// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeClient
import QuakeFoundation
import Testing

@Suite("Server message parser")
struct ServerMessageParserTests {
    private func parse(_ bytes: [UInt8]) throws(ProtocolViolation) -> [ServerMessage] {
        var parser = ServerMessageParser(bytes)
        var messages: [ServerMessage] = []
        while !parser.isAtEnd { messages.append(try parser.next().message) }
        return messages
    }

    @Test("The re-release's svc_achievement (52) is read and ignored; 53 is still illegible")
    func achievement() throws {
        let bytes: [UInt8] = [52] + Array("ACH_SECRET".utf8) + [0, 1]
        let messages = try parse(bytes)
        #expect(messages.count == 2)
        guard case .achievement(let name) = messages[0] else {
            Issue.record("\(messages[0])")
            return
        }
        #expect(name == "ACH_SECRET")
        #expect(throws: ProtocolViolation.self) { try parse([53]) }
    }

    @Test("A compact update reads its second flag byte, a long entity number and only the flagged fields")
    func entityUpdate() throws {
        var datagram = DatagramBuilder()
        datagram.byte(0x80 | 0x01 | 0x10)  // More bits, yaw.
        datagram.byte(0x40 | 0x04 | 0x20)  // Long entity, model, effects.
        datagram.short(300)
        datagram.byte(7)
        datagram.byte(Int(EntityEffects.muzzleFlash.rawValue))
        datagram.byte(64)  // Yaw: 64/256 of a turn.
        let messages = try parse(datagram.bytes)
        guard case .entityUpdate(let update) = messages.first else {
            Issue.record("expected an entity update, got \(messages)")
            return
        }
        #expect(update.entity == 300)
        #expect(update.model == 7)
        #expect(update.effects == .muzzleFlash)
        #expect(update.flags.isSuperset(of: [.signal, .moreBits, .yaw, .longEntity, .model, .effects]))
        #expect(update.angles == [nil, 90, nil])
        #expect(update.frame == nil && update.origin == [nil, nil, nil])
        var baseline = EntityState()
        baseline.frame = 3
        baseline.origin = SIMD3(1, 2, 3)
        let state = update.applied(to: baseline)
        #expect(state.frame == 3 && state.origin == SIMD3(1, 2, 3) && state.angles.y == 90 && state.model == 7)
    }

    @Test("Client data applies defaults for absent fields and scales velocity by 16")
    func clientData() throws {
        var datagram = DatagramBuilder()
        datagram.command(.clientData)
        datagram.short(Int(ClientDataFlags([.velocityY, .onGround, .weapon, .items]).rawValue))
        datagram.byte(-3)
        datagram.long(Int(ItemFlags.quad.rawValue))
        datagram.byte(5)  // Weapon model.
        datagram.short(-20)
        datagram.byte(9)
        for count in [1, 2, 3, 4, 8] { datagram.byte(count) }
        guard case .clientData(let data) = try parse(datagram.bytes).first else {
            Issue.record("expected client data")
            return
        }
        #expect(data.viewHeight == 22 && data.idealPitch == 0)
        #expect(data.velocity == SIMD3(0, -48, 0))
        #expect(data.items == .quad && data.isOnGround && !data.isInWater)
        #expect(data.weaponModel == 5 && data.health == -20 && data.ammo == 9)
        #expect(data.ammoCounts == [1, 2, 3, 4] && data.activeWeapon == 8)
    }

    @Test("Every temporary entity kind decodes, beams with their owner and end points")
    func temporaryEntities() throws {
        for kind in TemporaryEntityKind.allCases {
            var datagram = DatagramBuilder()
            datagram.command(.temporaryEntity)
            datagram.byte(Int(kind.rawValue))
            if [.lightning1, .lightning2, .lightning3, .beam].contains(kind) { datagram.short(4) }
            datagram.position(SIMD3(8, 16, 24))
            if [.lightning1, .lightning2, .lightning3, .beam].contains(kind) { datagram.position(SIMD3(80, 0, 0)) }
            if kind == .coloredExplosion {
                datagram.byte(10)
                datagram.byte(3)
            }
            let messages = try parse(datagram.bytes)
            #expect(messages.count == 1, "\(kind)")
            if kind == .lightning2, case .temporaryEntity(.beam(let beam, let owner, let start, let end)) = messages[0]
            {
                #expect(beam == .lightning2 && owner == 4 && start == SIMD3(8, 16, 24) && end == SIMD3(80, 0, 0))
            }
        }
    }

    @Test(
        "Truncating a message at any byte is reported, never read past",
        arguments: [
            ServerCommand.serverInfo, .clientData, .lightStyle, .sound, .particle, .damage, .spawnBaseline, .updateStat,
        ])
    func truncation(command: ServerCommand) throws {
        let complete = Self.sample(command)
        #expect(try parse(complete).count == 1)
        for length in 1..<complete.count {
            #expect(throws: ProtocolViolation.self, "\(command) cut to \(length) bytes") {
                try parse(Array(complete.prefix(length)))
            }
        }
    }

    @Test(
        "Invalid values name what is wrong",
        arguments: [
            ([99], "unknown command 99"),
            ([0], "svc_bad is not valid"),
            ([21], "svc_spawnbinary is not valid"),
            ([4, 14, 0, 0, 0], "protocol 14"),
            ([3, 32, 0, 0, 0, 0], "stat 32"),
            ([12, 64, 0], "light style 64"),
            ([23, 14], "temporary entity 14"),
            ([23, 12, 0, 0, 0, 0, 0, 0, 5, 0], "colour range is empty"),
            ([11, 15, 0, 0, 0, 0], "bad maxclients 0"),
            ([11, 15, 0, 0, 0, 17], "bad maxclients 17"),
        ] as [([UInt8], String)])
    func invalidValues(bytes: [UInt8], reason: String) {
        let violation = #expect(throws: ProtocolViolation.self) { try parse(bytes) }
        #expect(violation?.reason.contains(reason) == true, "\(violation?.reason ?? "")")
    }

    @Test("Random bytes either decode within the datagram or fail cleanly")
    func randomBytesStayInBounds() {
        var random = QuakeRandomGenerator(seed: 4)
        for _ in 0..<2000 {
            let bytes = (0..<(random.next() % 40)).map { _ in UInt8(random.next() & 0xff) }
            var parser = ServerMessageParser(bytes)
            while !parser.isAtEnd {
                guard (try? parser.next()) != nil else { break }
                #expect(parser.offset <= bytes.count)
            }
        }
    }

    private static func sample(_ command: ServerCommand) -> [UInt8] {
        var datagram = DatagramBuilder()
        switch command {
        case .serverInfo: datagram.serverInfo(map: "first", models: ["progs/player.mdl"], sounds: ["misc/null.wav"])
        case .clientData:
            datagram.command(.clientData)
            datagram.short(Int(ClientDataFlags([.viewHeight, .armor]).rawValue))
            datagram.byte(20)
            datagram.long(0)
            datagram.byte(100)
            datagram.short(100)
            for value in [1, 2, 3, 4, 5, 1] { datagram.byte(value) }
        case .lightStyle:
            datagram.command(.lightStyle)
            datagram.byte(1)
            datagram.string("mmnmmommommnonmmonqnmmo")
        case .sound:
            datagram.command(.sound)
            datagram.byte(3)
            datagram.byte(200)
            datagram.byte(32)
            datagram.short(9)
            datagram.byte(1)
            datagram.position(SIMD3(1, 2, 3))
        case .particle:
            datagram.command(.particle)
            datagram.position(.zero)
            for value in [16, -16, 0, 20, 73] { datagram.byte(value) }
        case .damage:
            datagram.command(.damage)
            datagram.byte(3)
            datagram.byte(10)
            datagram.position(SIMD3(5, 5, 5))
        case .spawnBaseline:
            datagram.command(.spawnBaseline)
            datagram.short(2)
            for value in [1, 0, 0, 0] { datagram.byte(value) }
            for _ in 0..<3 {
                datagram.short(8)
                datagram.byte(0)
            }
        default:
            datagram.command(.updateStat)
            datagram.byte(ClientStat.health.rawValue)
            datagram.long(100)
        }
        return datagram.bytes
    }
}
