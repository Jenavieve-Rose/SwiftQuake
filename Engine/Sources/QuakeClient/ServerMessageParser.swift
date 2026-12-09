// SPDX-License-Identifier: GPL-2.0-or-later
// Decoding follows id Software's WinQuake cl_parse.c (CL_ParseServerMessage) and cl_tent.c.
import QuakeFoundation

/// Decodes the messages packed into one server datagram or demo record, in order.
///
/// Decoding checks only what the bytes alone can tell: lengths, protocol numbers and fixed table sizes.
/// Checks that need the client's state (precache counts, sign-on order) happen when the client applies
/// the message.
public struct ServerMessageParser: Sendable {
    /// A decoded message with the byte that introduced it, as WinQuake's opcode trace records it.
    public struct Element: Sendable, Equatable {
        public let commandByte: UInt8
        public let message: ServerMessage
    }

    public static let protocolVersion = 15
    public static let maximumLightStyleLength = 63
    public static let maximumClients = 16
    public static let lightStyleCount = 64

    var reader: NetworkMessageReader

    public init(_ bytes: [UInt8]) {
        reader = NetworkMessageReader(bytes)
    }

    /// Where the next message starts, from the start of the datagram.
    public var offset: Int { reader.offset }
    public var isAtEnd: Bool { reader.isAtEnd }

    /// Decodes the next message. On failure the parser should be discarded; the datagram is unusable.
    public mutating func next() throws(ProtocolViolation) -> Element {
        let commandByte = UInt8(try byte())
        if commandByte & ServerCommand.entityUpdateMarker != 0 {
            let update = try entityUpdate(lowFlags: UInt16(commandByte & ~ServerCommand.entityUpdateMarker))
            return Element(commandByte: commandByte, message: .entityUpdate(update))
        }
        guard let command = ServerCommand(rawValue: commandByte) else {
            throw ProtocolViolation("unknown command \(commandByte)")
        }
        return Element(commandByte: commandByte, message: try message(for: command))
    }

    private mutating func message(for command: ServerCommand) throws(ProtocolViolation) -> ServerMessage {
        switch command {
        case .bad, .spawnBinary: throw ProtocolViolation("\(command.protocolName) is not valid from a server")
        case .nop: return .nop
        case .disconnect: return .disconnect
        case .updateStat: return try updateStat()
        case .version: return .version(try protocolNumber())
        case .setView: return .setView(entity: try short())
        case .sound: return .sound(try soundStart())
        case .time: return .time(try float())
        case .print: return .print(try string())
        case .stuffText: return .stuffText(try string())
        case .setAngle: return .setAngle(SIMD3(try angle(), try angle(), try angle()))
        case .serverInfo: return .serverInfo(try serverInfo())
        case .lightStyle: return try lightStyle()
        case .updateName: return .updateName(player: try byte(), name: try string())
        case .updateFrags: return .updateFrags(player: try byte(), frags: try short())
        case .clientData: return .clientData(try clientData())
        case .stopSound:
            let channel = try short()
            return .stopSound(entity: channel >> 3, channel: channel & 7)
        case .updateColors: return .updateColors(player: try byte(), colors: try byte())
        case .particle: return try particle()
        case .damage: return .damage(armor: try byte(), blood: try byte(), from: try position())
        case .spawnStatic: return .spawnStatic(try entityState())
        case .spawnBaseline: return .spawnBaseline(entity: try short(), try entityState())
        case .temporaryEntity: return .temporaryEntity(try temporaryEntity())
        case .setPause: return .setPause(try byte() != 0)
        case .signOnNumber: return .signOnNumber(try byte())
        case .centerPrint: return .centerPrint(try string())
        case .killedMonster: return .killedMonster
        case .foundSecret: return .foundSecret
        case .spawnStaticSound:
            return .spawnStaticSound(
                origin: try position(), sound: try byte(), volume: try byte(), attenuation: Float(try byte()) / 64)
        case .intermission: return .intermission
        case .finale: return .finale(try string())
        case .cdTrack: return .cdTrack(track: try byte(), loop: try byte())
        case .sellScreen: return .sellScreen
        case .cutscene: return .cutscene(try string())
        case .achievement: return .achievement(try string())
        }
    }

    private mutating func updateStat() throws(ProtocolViolation) -> ServerMessage {
        let index = try byte()
        guard index < ClientStats.count else { throw ProtocolViolation("stat \(index) is out of range") }
        return .updateStat(index: index, value: try long())
    }

    mutating func protocolNumber() throws(ProtocolViolation) -> Int {
        let version = try long()
        guard version == Self.protocolVersion else {
            throw ProtocolViolation("server uses protocol \(version), not \(Self.protocolVersion)")
        }
        return version
    }

    private mutating func lightStyle() throws(ProtocolViolation) -> ServerMessage {
        let index = try byte()
        guard index < Self.lightStyleCount else { throw ProtocolViolation("light style \(index) is out of range") }
        let pattern = try string()
        guard pattern.unicodeScalars.count <= Self.maximumLightStyleLength else {
            throw ProtocolViolation("light style \(index) is longer than \(Self.maximumLightStyleLength)")
        }
        return .lightStyle(index: index, pattern: pattern)
    }

    private mutating func particle() throws(ProtocolViolation) -> ServerMessage {
        let origin = try position()
        let direction = SIMD3(try char(), try char(), try char()) * (1.0 / 16)
        let count = try byte()
        // A count of 255 asks for a full rocket explosion (`R_ParseParticleEffect`).
        return .particle(origin: origin, direction: direction, count: count == 255 ? 1024 : count, color: try byte())
    }
}
