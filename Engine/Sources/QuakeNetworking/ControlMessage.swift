// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake net.h (CCREQ_*, CCREP_*, NET_PROTOCOL_VERSION) and net_dgrm.c
// (_Datagram_CheckNewConnections, _Datagram_Connect).
import QuakeFoundation

/// A message of the connection protocol, version 3: how a client finds a server, asks about it and joins it.
///
/// Control messages travel on a server's listening port, inside a ``Datagram/control(_:)`` packet. A
/// client sends one of the four requests (`connectRequest`, `serverInfoRequest`, `playerInfoRequest`,
/// `ruleInfoRequest`) and the server answers with the matching reply (`accept` or `reject`,
/// `serverInfo`, `playerInfo`, `ruleInfo` or `ruleInfoEnd`). Each message is one command byte followed
/// by its fields, using the little-endian message fields of `MSG_Write*`; text is zero-terminated.
///
/// ```swift
/// let request = ControlMessage.connectRequest(
///     game: ControlMessage.gameName, version: ControlMessage.protocolVersion)
/// let bytes = Datagram.control(request).encoded
/// ```
public enum ControlMessage: Sendable, Equatable {
    /// `CCREQ_CONNECT`: a request to join, carrying the game name and protocol version.
    case connectRequest(game: String, version: UInt8)
    /// `CCREQ_SERVER_INFO`: a request for the server's description, carrying the game name and protocol version.
    case serverInfoRequest(game: String, version: UInt8)
    /// `CCREQ_PLAYER_INFO`: a request for the `player`th active player's description, counting from 0.
    case playerInfoRequest(player: UInt8)
    /// `CCREQ_RULE_INFO`: the server variable after `previous`, or the first when it is empty.
    case ruleInfoRequest(previous: String)
    /// `CCREP_ACCEPT`: the port the server opened for this client.
    case accept(port: Int32)
    /// `CCREP_REJECT`: a refusal to let the client join, with the reason to show the player.
    case reject(reason: String)
    /// `CCREP_SERVER_INFO`: the server's description.
    case serverInfo(ServerDescription)
    /// `CCREP_PLAYER_INFO`: one player's description.
    case playerInfo(PlayerDescription)
    /// `CCREP_RULE_INFO`: a server variable.
    case ruleInfo(name: String, value: String)
    /// `CCREP_RULE_INFO` with no variable: the list has ended.
    case ruleInfoEnd

    /// The protocol version every request and reply carries (`NET_PROTOCOL_VERSION`).
    public static let protocolVersion: UInt8 = 3
    /// The game name every request carries.
    public static let gameName = "QUAKE"

    /// The command byte that starts a control message's body.
    ///
    /// Requests (`CCREQ_*`) have the high bit clear and replies (`CCREP_*`) have it set. The cases of
    /// ``ControlMessage`` that share a reply command, `ruleInfo` and `ruleInfoEnd`, are told apart by
    /// whether any fields follow it.
    enum Command: UInt8 {
        /// `CCREQ_CONNECT`.
        case connectRequest = 0x01

        /// `CCREQ_SERVER_INFO`.
        case serverInfoRequest = 0x02

        /// `CCREQ_PLAYER_INFO`.
        case playerInfoRequest = 0x03

        /// `CCREQ_RULE_INFO`.
        case ruleInfoRequest = 0x04

        /// `CCREP_ACCEPT`.
        case accept = 0x81

        /// `CCREP_REJECT`.
        case reject = 0x82

        /// `CCREP_SERVER_INFO`.
        case serverInfo = 0x83

        /// `CCREP_PLAYER_INFO`.
        case playerInfo = 0x84

        /// `CCREP_RULE_INFO`.
        case ruleInfo = 0x85
    }

    /// The message's body: the command byte and its fields, without the packet's header word.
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

    /// Creates a message by reading a control packet's body.
    ///
    /// The body is what follows the header word, as ``encoded`` produces it. A `ruleInfo` command with
    /// nothing after it is read as ``ruleInfoEnd``.
    ///
    /// ```swift
    /// let message = try ControlMessage(decoding: [0x04, 0x00])
    /// // message == .ruleInfoRequest(previous: "")
    /// ```
    ///
    /// - Parameter body: The packet's bytes after the 4-byte header word.
    /// - Throws: ``MalformedDatagram/unknownKind`` when the command byte isn't one of ``Command``, and
    ///   ``MalformedDatagram/malformedControl`` when the fields are cut short or otherwise unreadable.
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
///
/// A server builds one when a client asks for `serverInfoRequest`, from its ``ServerAdvertisement``.
/// A client uses it to list the servers it finds on the network. All six fields go on the wire in the
/// order they are declared here.
///
/// ```swift
/// let server = ServerDescription(
///     address: "192.168.1.4:26000", hostName: "UNNAMED", levelName: "start", playerCount: 1,
///     maximumPlayers: 8)
/// let reply = ControlMessage.serverInfo(server)
/// ```
public struct ServerDescription: Sendable, Equatable {
    /// The address and port a client can connect to, as text such as `192.168.1.4:26000`.
    public var address: String

    /// The server's name, from the `hostname` variable.
    public var hostName: String

    /// The name of the level the server is running, such as `start`.
    public var levelName: String

    /// How many connections the server has open, the local player's included.
    public var playerCount: UInt8

    /// The most players the server allows.
    public var maximumPlayers: UInt8

    /// The connection protocol version the server speaks.
    public var protocolVersion: UInt8

    /// Creates a description from its fields.
    ///
    /// - Parameters:
    ///   - address: The address and port a client can connect to, as text.
    ///   - hostName: The server's name.
    ///   - levelName: The name of the running level.
    ///   - playerCount: How many connections are open.
    ///   - maximumPlayers: The most players the server allows.
    ///   - protocolVersion: The protocol version; defaults to ``ControlMessage/protocolVersion``.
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

    /// Creates a description by reading its six fields from a message.
    ///
    /// - Parameter reader: The reader, positioned at the first field. It is left after the last.
    /// - Throws: `NetworkMessageError` when the message ends before every field has been read.
    init(reading reader: inout NetworkMessageReader) throws(NetworkMessageError) {
        address = try reader.readString()
        hostName = try reader.readString()
        levelName = try reader.readString()
        playerCount = try reader.read(UInt8.self)
        maximumPlayers = try reader.read(UInt8.self)
        protocolVersion = try reader.read(UInt8.self)
    }

    /// Appends the description's six fields to a message, in the order ``init(reading:)`` reads them.
    ///
    /// - Parameter message: The message being built.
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
///
/// A server builds one for each `playerInfoRequest` from the matching entry of
/// ``ServerAdvertisement/players``, filling in ``number`` from the request. The fields go on the wire in
/// the order they are declared here.
///
/// ```swift
/// let player = PlayerDescription(
///     number: 0, name: "player", colors: 0, frags: 3, connectedTime: 120, address: "192.168.1.9:26001")
/// let reply = ControlMessage.playerInfo(player)
/// ```
public struct PlayerDescription: Sendable, Equatable {
    /// The player's place among the server's active players, counting from 0.
    public var number: UInt8

    /// The player's name.
    public var name: String

    /// The player's shirt and trouser colours, packed into one number.
    public var colors: Int32

    /// The player's score.
    public var frags: Int32

    /// Seconds since the player connected.
    public var connectedTime: Int32

    /// The player's network address, as text.
    public var address: String

    /// Creates a description from its fields.
    ///
    /// - Parameters:
    ///   - number: The player's place among the active players, from 0.
    ///   - name: The player's name.
    ///   - colors: The shirt and trouser colours, packed.
    ///   - frags: The player's score.
    ///   - connectedTime: Seconds since the player connected.
    ///   - address: The player's network address, as text.
    public init(number: UInt8, name: String, colors: Int32, frags: Int32, connectedTime: Int32, address: String) {
        self.number = number
        self.name = name
        self.colors = colors
        self.frags = frags
        self.connectedTime = connectedTime
        self.address = address
    }

    /// Creates a description by reading its six fields from a message.
    ///
    /// - Parameter reader: The reader, positioned at the first field. It is left after the last.
    /// - Throws: `NetworkMessageError` when the message ends before every field has been read.
    init(reading reader: inout NetworkMessageReader) throws(NetworkMessageError) {
        number = try reader.read(UInt8.self)
        name = try reader.readString()
        colors = try reader.read(Int32.self)
        frags = try reader.read(Int32.self)
        connectedTime = try reader.read(Int32.self)
        address = try reader.readString()
    }

    /// Appends the description's six fields to a message, in the order ``init(reading:)`` reads them.
    ///
    /// - Parameter message: The message being built.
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
    /// Appends 8-bit text to the message as `MSG_WriteString` does.
    ///
    /// A character above 255 cannot be on the wire; it is replaced with `?`, and a zero byte ends the
    /// string early, as it would in C.
    ///
    /// - Parameter text: The text to write.
    mutating func writeText(_ text: String) {
        let bytes = text.unicodeScalars.map { UInt8(exactly: $0.value) ?? UInt8(ascii: "?") }
        writeString(bytes: bytes.prefix { $0 != 0 })
    }
}
