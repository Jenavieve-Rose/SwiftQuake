// SPDX-License-Identifier: GPL-2.0-or-later
// Command numbers from id Software's WinQuake protocol.h (svc_*).

/// A command that starts a server-to-client message in protocol 15 (`svc_*` in WinQuake's `protocol.h`).
///
/// Every message a server sends begins with one byte. A byte with the top bit set (see
/// ``entityUpdateMarker``) is not a command at all but the first byte of a compact entity update; see
/// `UpdateFlags`. Any other byte is the raw value of one of these cases, followed by that command's
/// payload. The raw values are the numbers WinQuake assigns, so they must not change.
///
/// ```swift
/// let commandByte = UInt8(try byte())
/// if commandByte & ServerCommand.entityUpdateMarker != 0 {
///     // A compact entity update.
/// } else if let command = ServerCommand(rawValue: commandByte) {
///     print(command.protocolName)
/// }
/// ```
public enum ServerCommand: UInt8, Sendable, CaseIterable {
    /// `svc_bad`, which a server never sends; the client treats it as a protocol violation.
    case bad = 0

    /// `svc_nop`: a message with no payload that does nothing.
    case nop = 1

    /// `svc_disconnect`: the server is ending the connection.
    case disconnect = 2

    /// `svc_updatestat`: sets one of the player's stats, such as health or ammo.
    ///
    /// The payload is the stat's index as a byte, then its new value as a 32-bit integer.
    case updateStat = 3

    /// `svc_version`: the protocol number the server speaks, as a 32-bit integer.
    case version = 4

    /// `svc_setview`: names the entity the camera is attached to, as a 16-bit entity number.
    case setView = 5

    /// `svc_sound`: starts a sound at an entity's position.
    case sound = 6

    /// `svc_time`: the server's current time, as a float in seconds.
    case time = 7

    /// `svc_print`: a string to print in the client's console.
    case print = 8

    /// `svc_stufftext`: a string the client runs as if it had been typed at the console.
    case stuffText = 9

    /// `svc_setangle`: turns the player's view; the payload is three angles.
    case setAngle = 10

    /// `svc_serverinfo`: starts a level, giving its model and sound precache lists and the game type.
    case serverInfo = 11

    /// `svc_lightstyle`: sets the brightness pattern of a light style, as an index and a string.
    case lightStyle = 12

    /// `svc_updatename`: a player's name, as the player's number and a string.
    case updateName = 13

    /// `svc_updatefrags`: a player's score, as the player's number and a 16-bit value.
    case updateFrags = 14

    /// `svc_clientdata`: the per-frame state of the player's own view, such as weapon and view offset.
    case clientData = 15

    /// `svc_stopsound`: stops a sound; the payload is a 16-bit value holding the entity and channel.
    case stopSound = 16

    /// `svc_updatecolors`: a player's shirt and trouser colours, as the player's number and a byte.
    case updateColors = 17

    /// `svc_particle`: a burst of particles at a position, with a direction, a count and a colour.
    case particle = 18

    /// `svc_damage`: the armour and blood taken from a hit and the position it came from, which tint the
    /// screen and tilt the view.
    case damage = 19

    /// `svc_spawnstatic`: creates an entity that never changes, such as a torch.
    case spawnStatic = 20

    /// `svc_spawnbinary`, which protocol 15 never sends; the client treats it as a protocol violation.
    case spawnBinary = 21

    /// `svc_spawnbaseline`: the baseline state an entity's later updates are compared with.
    case spawnBaseline = 22

    /// `svc_temp_entity`: a short-lived effect such as a spark, an explosion or a lightning bolt.
    case temporaryEntity = 23

    /// `svc_setpause`: pauses or resumes the game; the payload is one byte that is non-zero to pause.
    case setPause = 24

    /// `svc_signonnum`: the stage of the sign-on handshake the server has reached, as a byte.
    case signOnNumber = 25

    /// `svc_centerprint`: a string to show in the middle of the screen.
    case centerPrint = 26

    /// `svc_killedmonster`: counts one more monster killed; it has no payload.
    case killedMonster = 27

    /// `svc_foundsecret`: counts one more secret found; it has no payload.
    case foundSecret = 28

    /// `svc_spawnstaticsound`: a sound that loops at a fixed position for the whole level.
    case spawnStaticSound = 29

    /// `svc_intermission`: shows the end-of-level screen; it has no payload.
    case intermission = 30

    /// `svc_finale`: shows the end-of-episode text, given as a string.
    case finale = 31

    /// `svc_cdtrack`: the CD track to play and the track to loop, as two bytes.
    case cdTrack = 32

    /// `svc_sellscreen`: shows the shareware sales screen; it has no payload.
    case sellScreen = 33

    /// `svc_cutscene`: shows the between-episode text, given as a string.
    case cutscene = 34

    /// The 2021 re-release's `svc_achievement`, sent when its mission-pack progs find a secret.
    ///
    /// WinQuake 1.09 never had it. The payload is a string, which the client reads and ignores, as
    /// Quakespasm does.
    case achievement = 52

    /// The byte that marks a compact entity update rather than a command.
    ///
    /// A message whose first byte has this bit set is an entity update, and the byte's other seven bits
    /// are the low flags of that update.
    public static let entityUpdateMarker: UInt8 = 0x80

    /// The name WinQuake gives the command, for diagnostics.
    ///
    /// Most commands return their `svc_` name from `protocol.h`. A command without an entry in the table
    /// returns `svc_` followed by the Swift case name, such as `svc_nop`.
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

/// A command that starts a client-to-server message (`clc_*` in WinQuake's `protocol.h`).
///
/// A client sends one byte, the raw value of one of these cases, followed by that command's payload.
///
/// ```swift
/// outgoing.write(ClientCommand.stringCommand.rawValue)
/// ```
public enum ClientCommand: UInt8, Sendable, CaseIterable {
    /// `clc_bad`, which a client never sends.
    case bad = 0

    /// `clc_nop`: a message with no payload that does nothing, sent to keep a remote connection alive.
    case nop = 1

    /// `clc_disconnect`: the client is leaving the server.
    case disconnect = 2

    /// `clc_move`: the player's movement and button state for one frame.
    case move = 3

    /// `clc_stringcmd`: a console command, as a string, for the server to run.
    case stringCommand = 4
}

/// The constants of protocol 15 that a client and a server both use (`protocol.h`, `quakedef.h`).
///
/// This type has no instances; it only groups the constants. The limits bound the messages the server
/// builds and the networking layer accepts, and the defaults name the values a message can leave out.
///
/// The two message sizes are always the classic profile's, whichever profile the level runs as. The sizes
/// that depend on the profile are in ``EngineLimits``, reached through ``EngineProfile/limits``.
///
/// ```swift
/// if datagram.count <= QuakeProtocol.maximumDatagram - 16 { send(datagram) }
/// ```
public enum QuakeProtocol {
    /// The protocol number that `svc_version` and `svc_serverinfo` carry (`PROTOCOL_VERSION`).
    public static let version: Int32 = 15

    /// The largest unreliable message under the classic profile, in bytes (`MAX_DATAGRAM`).
    ///
    /// The value is 1,024, the capacity of ``EngineLimits/datagram`` in ``EngineLimits/classic``.
    public static let maximumDatagram = EngineProfile.classic.limits.datagram.capacity

    /// The largest reliable message under the classic profile, in bytes (`NET_MAXMESSAGE`).
    ///
    /// The value is 8,192, the capacity of ``EngineLimits/reliableMessage`` in ``EngineLimits/classic``.
    public static let maximumMessage = EngineProfile.classic.limits.reliableMessage.capacity

    /// The height of the player's eyes above the entity's origin, in world units (`DEFAULT_VIEWHEIGHT`).
    ///
    /// A `svc_clientdata` message leaves out the view height when it has this value.
    public static let defaultViewHeight: Float = 22

    /// The volume of a sound, from 0 to 255, when its message leaves the volume out
    /// (`DEFAULT_SOUND_PACKET_VOLUME`).
    public static let defaultSoundVolume = 255

    /// The attenuation of a sound when its message leaves the attenuation out
    /// (`DEFAULT_SOUND_PACKET_ATTENUATION`).
    public static let defaultSoundAttenuation: Float = 1

    /// The game type byte in `svc_serverinfo` for a cooperative game (`GAME_COOP`).
    public static let cooperativeGame: UInt8 = 0

    /// The game type byte in `svc_serverinfo` for a deathmatch game (`GAME_DEATHMATCH`).
    public static let deathmatchGame: UInt8 = 1
}
