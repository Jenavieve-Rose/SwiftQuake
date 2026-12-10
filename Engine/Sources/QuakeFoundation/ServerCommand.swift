// SPDX-License-Identifier: GPL-2.0-or-later
// Command numbers from id Software's WinQuake protocol.h (svc_*).

/// The first byte of every server-to-client message in protocol 15.
///
/// A byte with the top bit set is not a command but a compact entity update; see `UpdateFlags`.
public enum ServerCommand: UInt8, Sendable, CaseIterable {
    case bad = 0
    case nop = 1
    case disconnect = 2
    case updateStat = 3
    case version = 4
    case setView = 5
    case sound = 6
    case time = 7
    case print = 8
    case stuffText = 9
    case setAngle = 10
    case serverInfo = 11
    case lightStyle = 12
    case updateName = 13
    case updateFrags = 14
    case clientData = 15
    case stopSound = 16
    case updateColors = 17
    case particle = 18
    case damage = 19
    case spawnStatic = 20
    case spawnBinary = 21
    case spawnBaseline = 22
    case temporaryEntity = 23
    case setPause = 24
    case signOnNumber = 25
    case centerPrint = 26
    case killedMonster = 27
    case foundSecret = 28
    case spawnStaticSound = 29
    case intermission = 30
    case finale = 31
    case cdTrack = 32
    case sellScreen = 33
    case cutscene = 34
    /// The 2021 re-release's `svc_achievement`, which its mission-pack progs send on finding a secret. WinQuake 1.09
    /// never had it; the string is read and ignored, as Quakespasm does.
    case achievement = 52

    /// The byte that marks a compact entity update rather than a command.
    public static let entityUpdateMarker: UInt8 = 0x80

    /// The name WinQuake gives the command, for diagnostics.
    public var protocolName: String {
        switch self {
        case .updateStat: "svc_updatestat"
        case .setView: "svc_setview"
        case .stuffText: "svc_stufftext"
        case .setAngle: "svc_setangle"
        case .serverInfo: "svc_serverinfo"
        case .lightStyle: "svc_lightstyle"
        case .updateName: "svc_updatename"
        case .updateFrags: "svc_updatefrags"
        case .clientData: "svc_clientdata"
        case .stopSound: "svc_stopsound"
        case .updateColors: "svc_updatecolors"
        case .spawnStatic: "svc_spawnstatic"
        case .spawnBinary: "svc_spawnbinary"
        case .spawnBaseline: "svc_spawnbaseline"
        case .temporaryEntity: "svc_temp_entity"
        case .setPause: "svc_setpause"
        case .signOnNumber: "svc_signonnum"
        case .centerPrint: "svc_centerprint"
        case .killedMonster: "svc_killedmonster"
        case .foundSecret: "svc_foundsecret"
        case .spawnStaticSound: "svc_spawnstaticsound"
        case .cdTrack: "svc_cdtrack"
        case .sellScreen: "svc_sellscreen"
        default: "svc_\(self)"
        }
    }
}

/// What a client sends its server (`clc_*` in protocol.h).
public enum ClientCommand: UInt8, Sendable, CaseIterable {
    case bad = 0
    case nop = 1
    case disconnect = 2
    case move = 3
    case stringCommand = 4
}

/// Constants of protocol 15 that both ends share (protocol.h, quakedef.h).
public enum QuakeProtocol {
    /// `PROTOCOL_VERSION`.
    public static let version: Int32 = 15
    /// `MAX_DATAGRAM`: the largest unreliable message.
    public static let maximumDatagram = EngineProfile.classic.limits.datagram.capacity
    /// `NET_MAXMESSAGE`: the largest reliable message.
    public static let maximumMessage = EngineProfile.classic.limits.reliableMessage.capacity
    /// `DEFAULT_VIEWHEIGHT`.
    public static let defaultViewHeight: Float = 22
    /// `DEFAULT_SOUND_PACKET_VOLUME` and `DEFAULT_SOUND_PACKET_ATTENUATION`.
    public static let defaultSoundVolume = 255
    public static let defaultSoundAttenuation: Float = 1
    /// `GAME_COOP` and `GAME_DEATHMATCH` in `svc_serverinfo`.
    public static let cooperativeGame: UInt8 = 0
    public static let deathmatchGame: UInt8 = 1
}
