// SPDX-License-Identifier: GPL-2.0-or-later
// Decoding follows id Software's WinQuake cl_parse.c (CL_ParseServerMessage) and cl_tent.c.
import QuakeFoundation

/// Decodes the messages packed into one server datagram or demo record, in order.
///
/// Decoding checks only what the bytes alone can tell: lengths, protocol numbers and fixed table sizes.
/// Checks that need the client's state (precache counts, sign-on order) happen when the client applies
/// the message.
///
/// Make one from a datagram's bytes and call ``next()`` until ``isAtEnd``. Each call returns one
/// ``Element``, which holds the ``ServerMessage`` and the byte that introduced it. The field readers are in
/// `ServerMessageParser+Fields.swift` and the larger records in `ServerMessageParser+Records.swift`.
///
/// ```swift
/// var parser = ServerMessageParser(datagram)
/// while !parser.isAtEnd {
///     let element = try parser.next()
///     client.apply(element.message)
/// }
/// ```
public struct ServerMessageParser: Sendable {
    /// A decoded message with the byte that introduced it, as WinQuake's opcode trace records it.
    ///
    /// Make elements with ``ServerMessageParser/next()``.
    public struct Element: Sendable, Equatable {
        /// The message's first byte: the `svc_` command, or an entity update's flags with the high bit set.
        public let commandByte: UInt8

        /// The decoded message.
        public let message: ServerMessage
    }

    /// The network protocol number the parser accepts (`PROTOCOL_VERSION`).
    public static let protocolVersion = 15

    /// The most characters a light style's pattern may have.
    public static let maximumLightStyleLength = 63

    /// The most players a server may declare.
    public static let maximumClients = 16

    /// The number of light styles, so a style index is below this.
    public static let lightStyleCount = 64

    /// The reader over the datagram's bytes, advanced by each field the parser reads.
    var reader: NetworkMessageReader

    /// Creates a parser positioned at the start of a datagram.
    ///
    /// - Parameter bytes: The datagram's bytes, or one demo record's.
    public init(_ bytes: [UInt8]) {
        reader = NetworkMessageReader(bytes)
    }

    /// Where the next message starts, from the start of the datagram.
    public var offset: Int { reader.offset }
    /// A Boolean value that indicates whether every byte has been read.
    public var isAtEnd: Bool { reader.isAtEnd }

    /// Decodes the next message.
    ///
    /// On failure the parser should be discarded; the datagram is unusable.
    ///
    /// A command byte with the high bit set is a compact entity update. Any other byte must be a known
    /// `svc_` command, as in `CL_ParseServerMessage` (`WinQuake/cl_parse.c`).
    ///
    /// - Returns: The message and the byte that introduced it.
    /// - Throws: ``ProtocolViolation`` when the bytes run out in the middle of a message, the command is
    ///   unknown or not valid from a server, or a field is out of range.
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

    /// Returns the message for a command whose byte has been read.
    ///
    /// - Parameter command: The `svc_` command that starts the message.
    /// - Returns: The decoded message.
    /// - Throws: ``ProtocolViolation`` when a field is truncated or out of range, or the command isn't
    ///   valid from a server.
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

    /// Reads the fields of `svc_updatestat`: the statistic's index, then its value.
    ///
    /// - Returns: The ``ServerMessage/updateStat(index:value:)`` message.
    /// - Throws: ``ProtocolViolation`` when the index is `ClientStats.count` or more, or the bytes run out.
    private mutating func updateStat() throws(ProtocolViolation) -> ServerMessage {
        let index = try byte()
        guard index < ClientStats.count else { throw ProtocolViolation("stat \(index) is out of range") }
        return .updateStat(index: index, value: try long())
    }

    /// Reads a protocol number and checks that it is the one this client speaks.
    ///
    /// - Returns: The protocol number, which equals ``protocolVersion``.
    /// - Throws: ``ProtocolViolation`` when the number differs or the bytes run out.
    mutating func protocolNumber() throws(ProtocolViolation) -> Int {
        let version = try long()
        guard version == Self.protocolVersion else {
            throw ProtocolViolation("server uses protocol \(version), not \(Self.protocolVersion)")
        }
        return version
    }

    /// Reads the fields of `svc_lightstyle`: the style's index, then its pattern.
    ///
    /// - Returns: The ``ServerMessage/lightStyle(index:pattern:)`` message.
    /// - Throws: ``ProtocolViolation`` when the index is ``lightStyleCount`` or more, the pattern is longer
    ///   than ``maximumLightStyleLength``, or the bytes run out.
    private mutating func lightStyle() throws(ProtocolViolation) -> ServerMessage {
        let index = try byte()
        guard index < Self.lightStyleCount else { throw ProtocolViolation("light style \(index) is out of range") }
        let pattern = try string()
        guard pattern.unicodeScalars.count <= Self.maximumLightStyleLength else {
            throw ProtocolViolation("light style \(index) is longer than \(Self.maximumLightStyleLength)")
        }
        return .lightStyle(index: index, pattern: pattern)
    }

    /// Reads the fields of `svc_particle`: origin, direction, count and colour.
    ///
    /// The direction's three signed bytes are scaled by 1/16, as `R_ParseParticleEffect` does.
    ///
    /// - Returns: The ``ServerMessage/particle(origin:direction:count:color:)`` message.
    /// - Throws: ``ProtocolViolation`` when the bytes run out.
    private mutating func particle() throws(ProtocolViolation) -> ServerMessage {
        let origin = try position()
        let direction = SIMD3(try char(), try char(), try char()) * (1.0 / 16)
        let count = try byte()
        // A count of 255 asks for a full rocket explosion (`R_ParseParticleEffect`).
        return .particle(origin: origin, direction: direction, count: count == 255 ? 1024 : count, color: try byte())
    }
}
