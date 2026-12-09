// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake net.h (CCREQ_*, CCREP_*, NET_PROTOCOL_VERSION) and net_dgrm.c
// (_Datagram_CheckNewConnections, _Datagram_Connect).
import QuakeFoundation

/// The connection protocol, version 3: how a client finds a server, asks about it and joins it.
/// Bodies use the little-endian message fields of `MSG_Write*`.
public enum ControlMessage: Sendable, Equatable {
    /// `CCREQ_CONNECT`: game name and protocol version.
    case connectRequest(game: String, version: UInt8)
    /// `CCREQ_SERVER_INFO`.
    case serverInfoRequest(game: String, version: UInt8)
    /// `CCREQ_PLAYER_INFO`: the nth active player.
    case playerInfoRequest(player: UInt8)
    /// `CCREQ_RULE_INFO`: the server variable after `previous`, or the first when it is empty.
    case ruleInfoRequest(previous: String)
    /// `CCREP_ACCEPT`: the port the server opened for this client.
    case accept(port: Int32)
    /// `CCREP_REJECT`.
    case reject(reason: String)
    /// `CCREP_SERVER_INFO`.
    case serverInfo(ServerDescription)
    /// `CCREP_PLAYER_INFO`.
    case playerInfo(PlayerDescription)
    /// `CCREP_RULE_INFO`: a server variable.
    case ruleInfo(name: String, value: String)
    /// `CCREP_RULE_INFO` with no variable: the list has ended.
    case ruleInfoEnd

    /// `NET_PROTOCOL_VERSION`.
    public static let protocolVersion: UInt8 = 3
    /// The game name every request carries.
    public static let gameName = "QUAKE"

    enum Command: UInt8 {
        case connectRequest = 0x01
        case serverInfoRequest = 0x02
        case playerInfoRequest = 0x03
        case ruleInfoRequest = 0x04
        case accept = 0x81
        case reject = 0x82
        case serverInfo = 0x83
        case playerInfo = 0x84
        case ruleInfo = 0x85
    }

    /// The body after the header word.
    var encoded: [UInt8] {
        var message = NetworkMessageWriter()
        switch self {
        case .connectRequest(let game, let version), .serverInfoRequest(let game, let version):
            let isConnect = if case .connectRequest = self { true } else { false }
            message.write((isConnect ? Command.connectRequest : .serverInfoRequest).rawValue)
            message.writeText(game)
            message.write(version)
        case .playerInfoRequest(let player):
            message.write(Command.playerInfoRequest.rawValue)
            message.write(player)
        case .ruleInfoRequest(let previous):
            message.write(Command.ruleInfoRequest.rawValue)
            message.writeText(previous)
        case .accept(let port):
            message.write(Command.accept.rawValue)
            message.write(port)
        case .reject(let reason):
            message.write(Command.reject.rawValue)
            message.writeText(reason)
        case .serverInfo(let server):
            message.write(Command.serverInfo.rawValue)
            server.write(to: &message)
        case .playerInfo(let player):
            message.write(Command.playerInfo.rawValue)
            player.write(to: &message)
        case .ruleInfo(let name, let value):
            message.write(Command.ruleInfo.rawValue)
            message.writeText(name)
            message.writeText(value)
        case .ruleInfoEnd:
            message.write(Command.ruleInfo.rawValue)
        }
        return message.bytes
    }

    init(decoding body: [UInt8]) throws(MalformedDatagram) {
        var reader = NetworkMessageReader(body)
        do {
            guard let command = Command(rawValue: try reader.read(UInt8.self)) else {
                throw MalformedDatagram.unknownKind
            }
            switch command {
            case .connectRequest:
                self = .connectRequest(game: try reader.readString(), version: try reader.read(UInt8.self))
            case .serverInfoRequest:
                self = .serverInfoRequest(game: try reader.readString(), version: try reader.read(UInt8.self))
            case .playerInfoRequest: self = .playerInfoRequest(player: try reader.read(UInt8.self))
            case .ruleInfoRequest: self = .ruleInfoRequest(previous: try reader.readString())
            case .accept: self = .accept(port: try reader.read(Int32.self))
            case .reject: self = .reject(reason: try reader.readString())
            case .serverInfo: self = .serverInfo(try ServerDescription(reading: &reader))
            case .playerInfo: self = .playerInfo(try PlayerDescription(reading: &reader))
            case .ruleInfo:
                self =
                    reader.isAtEnd
                    ? .ruleInfoEnd : .ruleInfo(name: try reader.readString(), value: try reader.readString())
            }
        } catch let error as MalformedDatagram {
            throw error
        } catch {
            throw .malformedControl
        }
    }
}

/// What a server says about itself (`CCREP_SERVER_INFO`).
public struct ServerDescription: Sendable, Equatable {
    public var address: String
    public var hostName: String
    public var levelName: String
    public var playerCount: UInt8
    public var maximumPlayers: UInt8
    public var protocolVersion: UInt8

    public init(
        address: String, hostName: String, levelName: String, playerCount: UInt8, maximumPlayers: UInt8,
        protocolVersion: UInt8 = ControlMessage.protocolVersion
    ) {
        self.address = address
        self.hostName = hostName
        self.levelName = levelName
        self.playerCount = playerCount
        self.maximumPlayers = maximumPlayers
        self.protocolVersion = protocolVersion
    }

    init(reading reader: inout NetworkMessageReader) throws(NetworkMessageError) {
        address = try reader.readString()
        hostName = try reader.readString()
        levelName = try reader.readString()
        playerCount = try reader.read(UInt8.self)
        maximumPlayers = try reader.read(UInt8.self)
        protocolVersion = try reader.read(UInt8.self)
    }

    func write(to message: inout NetworkMessageWriter) {
        message.writeText(address)
        message.writeText(hostName)
        message.writeText(levelName)
        message.write(playerCount)
        message.write(maximumPlayers)
        message.write(protocolVersion)
    }
}

/// What a server says about one player (`CCREP_PLAYER_INFO`).
public struct PlayerDescription: Sendable, Equatable {
    public var number: UInt8
    public var name: String
    public var colors: Int32
    public var frags: Int32
    /// Seconds since the player connected.
    public var connectedTime: Int32
    public var address: String

    public init(number: UInt8, name: String, colors: Int32, frags: Int32, connectedTime: Int32, address: String) {
        self.number = number
        self.name = name
        self.colors = colors
        self.frags = frags
        self.connectedTime = connectedTime
        self.address = address
    }

    init(reading reader: inout NetworkMessageReader) throws(NetworkMessageError) {
        number = try reader.read(UInt8.self)
        name = try reader.readString()
        colors = try reader.read(Int32.self)
        frags = try reader.read(Int32.self)
        connectedTime = try reader.read(Int32.self)
        address = try reader.readString()
    }

    func write(to message: inout NetworkMessageWriter) {
        message.write(number)
        message.writeText(name)
        message.write(colors)
        message.write(frags)
        message.write(connectedTime)
        message.writeText(address)
    }
}

extension NetworkMessageWriter {
    /// `MSG_WriteString` of 8-bit text. A character above 255 cannot be on the wire; it is replaced
    /// with `?`, and a zero byte ends the string early, as it would in C.
    mutating func writeText(_ text: String) {
        let bytes = text.unicodeScalars.map { UInt8(exactly: $0.value) ?? UInt8(ascii: "?") }
        writeString(bytes: bytes.prefix { $0 != 0 })
    }
}
