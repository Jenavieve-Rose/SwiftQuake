// SPDX-License-Identifier: GPL-2.0-or-later
// Field order follows id Software's WinQuake cl_parse.c (CL_ParseUpdate, CL_ParseBaseline,
// CL_ParseClientdata, CL_ParseServerInfo, CL_ParseStartSoundPacket) and cl_tent.c (CL_ParseTEnt).
import QuakeFoundation

extension ServerMessageParser {
    /// The most precache entries a server may send, slot 0 included (`MAX_MODELS`, `MAX_SOUNDS`).
    public static let maximumPrecacheCount = 256

    /// Precache paths are copied into 64-byte buffers (`MAX_QPATH`).
    public static let maximumPathLength = 63

    /// Reads a compact entity update after its first command byte.
    ///
    /// The byte's low seven bits are the first flags. If they include `.moreBits`, a second byte holds
    /// the next eight. Only the fields the flags name follow (`CL_ParseUpdate`).
    ///
    /// - Parameter lowFlags: The command byte with the high bit cleared.
    /// - Returns: The update, with `nil` for every field that wasn't sent.
    /// - Throws: ``ProtocolViolation`` when the bytes run out.
    mutating func entityUpdate(lowFlags: UInt16) throws(ProtocolViolation) -> EntityUpdate {
        var flags = UpdateFlags(rawValue: lowFlags).union(.signal)
        if flags.contains(.moreBits) { flags.formUnion(UpdateFlags(rawValue: UInt16(try byte()) << 8)) }
        var update = EntityUpdate()
        update.flags = flags
        update.entity = flags.contains(.longEntity) ? try short() : try byte()
        if flags.contains(.model) { update.model = try byte() }
        if flags.contains(.frame) { update.frame = try byte() }
        if flags.contains(.colormap) { update.colormap = try byte() }
        if flags.contains(.skin) { update.skin = try byte() }
        if flags.contains(.effects) { update.effects = EntityEffects(rawValue: UInt8(try byte())) }
        for axis in 0..<3 {
            if flags.contains(UpdateFlags.originAxes[axis]) { update.origin[axis] = try coordinate() }
            if flags.contains(UpdateFlags.angleAxes[axis]) { update.angles[axis] = try angle() }
        }
        return update
    }

    /// Reads a full entity state, as in a baseline (`CL_ParseBaseline`).
    ///
    /// - Returns: The state, with no effects.
    /// - Throws: ``ProtocolViolation`` when the bytes run out.
    mutating func entityState() throws(ProtocolViolation) -> EntityState {
        var state = EntityState()
        state.model = try byte()
        state.frame = try byte()
        state.colormap = try byte()
        state.skin = try byte()
        for axis in 0..<3 {
            state.origin[axis] = try coordinate()
            state.angles[axis] = try angle()
        }
        return state
    }

    /// Reads the fields of `svc_clientdata` that its flags word says are present.
    ///
    /// - Returns: The player state; absent optional fields keep their defaults.
    /// - Throws: ``ProtocolViolation`` when the bytes run out.
    mutating func clientData() throws(ProtocolViolation) -> ClientData {
        let flags = ClientDataFlags(rawValue: try unsignedShort())
        var data = ClientData()
        if flags.contains(.viewHeight) { data.viewHeight = try char() }
        if flags.contains(.idealPitch) { data.idealPitch = try char() }
        for axis in 0..<3 {
            if flags.contains(ClientDataFlags.punchAxes[axis]) { data.punchAngles[axis] = try char() }
            if flags.contains(ClientDataFlags.velocityAxes[axis]) { data.velocity[axis] = try char() * 16 }
        }
        // The item bits are always present; the server always sets `items` in the flags.
        data.items = ItemFlags(rawValue: UInt32(truncatingIfNeeded: try long()))
        data.isOnGround = flags.contains(.onGround)
        data.isInWater = flags.contains(.inWater)
        if flags.contains(.weaponFrame) { data.weaponFrame = try byte() }
        if flags.contains(.armor) { data.armor = try byte() }
        if flags.contains(.weapon) { data.weaponModel = try byte() }
        data.health = try short()
        data.ammo = try byte()
        for index in 0..<4 { data.ammoCounts[index] = try byte() }
        data.activeWeapon = try byte()
        return data
    }

    /// Reads the fields of `svc_serverinfo`: the protocol, player count, game type, level name and the
    /// model and sound precache lists.
    ///
    /// - Returns: The level's description.
    /// - Throws: ``ProtocolViolation`` when the protocol differs, the player count isn't 1 to
    ///   ``maximumClients``, a list or a path is too long, or the bytes run out.
    mutating func serverInfo() throws(ProtocolViolation) -> ServerInfo {
        _ = try protocolNumber()
        var info = ServerInfo()
        info.maximumClients = try byte()
        guard (1...Self.maximumClients).contains(info.maximumClients) else {
            throw ProtocolViolation("bad maxclients \(info.maximumClients)")
        }
        info.gameType = try byte()
        info.levelName = try string()
        info.modelNames = try precacheList(kind: "model")
        info.soundNames = try precacheList(kind: "sound")
        return info
    }

    /// Reads a list of paths ended by an empty string, and returns it with the empty slot 0 in front.
    ///
    /// - Parameter kind: The word for the list's contents, used in error messages: `"model"` or `"sound"`.
    /// - Returns: The paths, with an empty string at index 0 and the first path at index 1.
    /// - Throws: ``ProtocolViolation`` when the list reaches ``maximumPrecacheCount`` entries, a path is
    ///   longer than ``maximumPathLength``, or the bytes run out.
    private mutating func precacheList(kind: String) throws(ProtocolViolation) -> [String] {
        var names = [""]
        while true {
            let name = try string()
            if name.isEmpty { return names }
            guard names.count < Self.maximumPrecacheCount else {
                throw ProtocolViolation("server sent too many \(kind) precaches")
            }
            guard name.unicodeScalars.count <= Self.maximumPathLength else {
                throw ProtocolViolation("\(kind) precache path is too long: \(name)")
            }
            names.append(name)
        }
    }

    /// Reads a `svc_sound` packet: a flags byte, the optional volume and attenuation, then the channel,
    /// sound and origin (`CL_ParseStartSoundPacket`).
    ///
    /// - Returns: The sound, with the default volume and attenuation where the flags leave them out.
    /// - Throws: ``ProtocolViolation`` when the bytes run out.
    mutating func soundStart() throws(ProtocolViolation) -> SoundStart {
        let fields = SoundFieldFlags(rawValue: UInt8(try byte()))
        var sound = SoundStart()
        if fields.contains(.volume) { sound.volume = try byte() }
        if fields.contains(.attenuation) { sound.attenuation = Float(try byte()) / 64 }
        let channel = try short()
        sound.entity = channel >> 3
        sound.channel = channel & 7
        sound.sound = try byte()
        sound.origin = try position()
        return sound
    }

    /// Reads a `svc_temp_entity` message: a kind byte and the fields that kind carries (`CL_ParseTEnt`).
    ///
    /// - Returns: The effect.
    /// - Throws: ``ProtocolViolation`` when the kind is unknown, a coloured explosion's colour range is
    ///   empty, or the bytes run out.
    mutating func temporaryEntity() throws(ProtocolViolation) -> TemporaryEntity {
        let code = try byte()
        guard let kind = TemporaryEntityKind(rawValue: UInt8(code)) else {
            throw ProtocolViolation("unknown temporary entity \(code)")
        }
        switch kind {
        case .lightning1, .lightning2, .lightning3, .beam:
            let beam: BeamKind =
                switch kind {
                case .lightning1: .lightning1
                case .lightning2: .lightning2
                case .lightning3: .lightning3
                default: .grapple
                }
            return .beam(beam, entity: try short(), start: try position(), end: try position())
        case .explosion: return .explosion(origin: try position())
        case .tarbabyExplosion: return .tarbabyExplosion(origin: try position())
        case .lavaSplash: return .lavaSplash(origin: try position())
        case .teleport: return .teleportSplash(origin: try position())
        case .coloredExplosion:
            let origin = try position()
            let colorStart = try byte()
            let colorLength = try byte()
            // `R_ParticleExplosion2` takes the colour modulo the length.
            guard colorLength > 0 else { throw ProtocolViolation("explosion colour range is empty") }
            return .coloredExplosion(origin: origin, colorStart: colorStart, colorLength: colorLength)
        case .spike, .superSpike, .gunshot, .wizardSpike, .knightSpike:
            return .impact(kind, origin: try position())
        }
    }
}
