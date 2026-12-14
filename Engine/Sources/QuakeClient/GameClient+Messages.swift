// SPDX-License-Identifier: GPL-2.0-or-later
// Message handling follows id Software's WinQuake cl_parse.c (CL_ParseServerMessage).
import QuakeCommands

extension GameClient {
    /// Applies one message from the server to the client's state (`CL_ParseServerMessage`).
    ///
    /// Each case of the message updates the matching part of the state: statistics, sounds, entities,
    /// the console, sign-on and so on. A level's server-info message starts a new level.
    ///
    /// - Parameter message: The decoded server message.
    /// - Throws: `ProtocolViolation` when the message names a model, sound, entity or player the client
    ///   doesn't have, or its sign-on stage or time is invalid.
    mutating func apply(_ message: ServerMessage) throws {
        switch message {
        case .nop, .version: break
        case .disconnect: isDisconnected = true
        case .updateStat(let index, let value): try updateStat(index, to: value)
        case .setView(let entity): state.viewEntity = try requireEntity(entity)
        case .sound(let sound): try startSound(sound)
        case .time(let time): try receiveServerTime(time)
        case .print(let text): appendPrinted(text)
        case .stuffText(let text): commands.append(text)
        case .setAngle(let angles): state.viewAngles = angles
        case .serverInfo(let info): try startLevel(info)
        case .lightStyle(let index, let pattern): state.lightStyles[index] = pattern
        case .updateName(let player, let name): state.scores[try requirePlayer(player)].name = name
        case .updateFrags(let player, let frags): state.scores[try requirePlayer(player)].frags = frags
        case .updateColors(let player, let colors): state.scores[try requirePlayer(player)].colors = colors
        case .clientData(let data): try applyClientData(data)
        case .stopSound(let entity, let channel): state.sounds.append(.stop(entity: entity, channel: channel))
        case .particle(let origin, let direction, let count, let color):
            effects.runParticleEffect(
                at: origin, direction: direction, count: count, color: color, time: state.time, random: &random)
        case .damage(let armor, let blood, let source): applyDamage(armor: armor, blood: blood, from: source)
        case .spawnStatic(let entity): try spawnStatic(entity)
        case .spawnBaseline(let entity, let baseline): try setBaseline(baseline, of: entity)
        case .temporaryEntity(let entity): spawnTemporaryEntity(entity)
        case .setPause(let isPaused): state.isPaused = isPaused
        case .signOnNumber(let stage): try advanceSignOn(to: stage)
        case .centerPrint(let text): centerPrint(text)
        case .killedMonster: state.stats[.monsters] += 1
        case .foundSecret: state.stats[.secrets] += 1
        case .spawnStaticSound(let origin, let sound, let volume, let attenuation):
            try spawnStaticSound(StaticSound(origin: origin, sound: sound, volume: volume, attenuation: attenuation))
        case .intermission: endLevel(.scoreboard, text: nil)
        case .finale(let text): endLevel(.finale, text: text)
        case .cutscene(let text): endLevel(.cutscene, text: text)
        case .achievement: break
        case .cdTrack(let track, let loop): (state.cdTrack, state.loopTrack) = (track, loop)
        case .sellScreen: state.showsSellScreen = true
        case .entityUpdate(let update): try applyUpdate(update)
        }
    }

    /// Sets a player statistic, as `svc_updatestat` does.
    ///
    /// - Parameters:
    ///   - index: The statistic's number.
    ///   - value: The new value.
    /// - Throws: `ProtocolViolation` when the statistic is the weapon model and the model is out of range.
    private mutating func updateStat(_ index: Int, to value: Int) throws {
        if index == ClientStat.weapon.rawValue { try requireModel(value) }
        state.stats.set(index: index, to: value)
    }

    /// Records a sound for the audio to start (`CL_ParseStartSoundPacket`).
    ///
    /// The entity number may be as high as the level's ``entityCapacity``, one past the last entity, because
    /// WinQuake accepts `MAX_EDICTS` itself here.
    ///
    /// - Parameter sound: The sound's number, entity, channel, origin, volume and attenuation.
    /// - Throws: `ProtocolViolation` when the sound or entity number is out of range.
    private mutating func startSound(_ sound: SoundStart) throws {
        try requireSound(sound.sound)
        // `CL_ParseStartSoundPacket` accepts entity numbers up to and including MAX_EDICTS.
        guard (0...entityCapacity).contains(sound.entity) else {
            throw ProtocolViolation("sound on entity \(sound.entity)")
        }
        state.sounds.append(.start(sound))
    }

    /// Records a looping sound fixed in the world (`CL_ParseStaticSound`).
    ///
    /// - Parameter sound: The static sound.
    /// - Throws: `ProtocolViolation` when the sound number is out of range.
    private mutating func spawnStaticSound(_ sound: StaticSound) throws {
        try requireSound(sound.sound)
        state.staticSounds.append(sound)
    }

    /// Records the server time from a `svc_time` message and keeps the one before it.
    ///
    /// - Parameter time: The server time, in seconds.
    /// - Throws: `ProtocolViolation` when `time` is negative or not finite.
    private mutating func receiveServerTime(_ time: Float) throws {
        guard time.isFinite, time >= 0 else { throw ProtocolViolation("invalid server time \(time)") }
        state.previousServerTime = state.serverTime
        state.serverTime = Double(time)
    }

    /// Moves sign-on to a later stage and sends the reply the stage needs (`CL_SignonReply`).
    ///
    /// - Parameter stage: The new stage, past the current one and no more than the signed-on stage.
    /// - Throws: `ProtocolViolation` when `stage` isn't in that range.
    private mutating func advanceSignOn(to stage: Int) throws {
        guard stage > signOn, stage <= Self.signedOn else {
            throw ProtocolViolation("received sign-on \(stage) when at \(signOn)")
        }
        signOn = stage
        replyToSignOn()
    }

    /// Adds text to the console and its notify lines (`Con_Printf`).
    ///
    /// The client keeps the most recent 64 pieces of text.
    ///
    /// - Parameter text: The text to print, which may hold console control characters.
    public mutating func appendPrinted(_ text: String) {
        state.printedText.append(text)
        state.printedCount += 1
        if state.printedText.count > 64 { state.printedText.removeFirst() }
    }

    /// Shows text in the middle of the screen, from now (`SCR_CenterPrint`).
    ///
    /// - Parameter text: The text to show.
    private mutating func centerPrint(_ text: String) {
        state.centerText = text
        state.centerPrintTime = state.time
    }

    /// Ends the level with a scoreboard, finale or cutscene.
    ///
    /// - Parameters:
    ///   - kind: Which intermission screen to show.
    ///   - text: The finale or cutscene text, shown as centre-printed text; `nil` for the scoreboard.
    private mutating func endLevel(_ kind: IntermissionKind, text: String?) {
        state.intermission = kind
        state.completedTime = state.time
        if let text { centerPrint(text) }
    }

    /// Starts a short-lived effect such as an explosion or beam (`CL_ParseTEnt`).
    ///
    /// If the effect makes a sound, the sound is recorded for the audio to play.
    ///
    /// - Parameter entity: The temporary entity message.
    private mutating func spawnTemporaryEntity(_ entity: TemporaryEntity) {
        let sound = effects.spawn(entity, time: state.time, random: &random)
        if let sound { state.sounds.append(.local(path: sound.path, origin: sound.origin)) }
    }

    // MARK: Checks that need the client's state

    /// Checks that `index` names a model the level precached.
    ///
    /// - Parameter index: The model number, where 0 is no model.
    /// - Throws: `ProtocolViolation` when `index` is outside the level's model list.
    func requireModel(_ index: Int) throws {
        let count = state.world?.models.count ?? 1
        guard (0..<count).contains(index) else { throw ProtocolViolation("model \(index) was not precached") }
    }

    /// Checks that a colormap number is no more than the level's player count.
    ///
    /// - Parameter colormap: The colormap number: 0, or a player number plus one.
    /// - Throws: `ProtocolViolation` when `colormap` is past the player count.
    func requireColormap(_ colormap: Int) throws {
        guard (0...state.maximumClients).contains(colormap) else {
            throw ProtocolViolation("colormap \(colormap) is past maxclients \(state.maximumClients)")
        }
    }

    /// Checks that `index` names a sound the level precached.
    ///
    /// - Parameter index: The sound number.
    /// - Throws: `ProtocolViolation` when `index` is outside the level's sound list.
    private func requireSound(_ index: Int) throws {
        let count = state.world?.soundNames.count ?? 1
        guard (0..<count).contains(index) else { throw ProtocolViolation("sound \(index) was not precached") }
    }

    /// Checks that an entity number is one the client can track.
    ///
    /// The limit is the level's ``entityCapacity``: 600, or 32,000 under the extended profile.
    ///
    /// - Parameter entity: The entity number.
    /// - Returns: `entity`, unchanged.
    /// - Throws: `ProtocolViolation` when `entity` is outside 0 to ``entityCapacity`` less one.
    func requireEntity(_ entity: Int) throws -> Int {
        guard (0..<entityCapacity).contains(entity) else {
            throw ProtocolViolation("entity \(entity) is out of range")
        }
        return entity
    }

    /// Checks that a player number is within the level's player count.
    ///
    /// - Parameter player: The player number.
    /// - Returns: `player`, unchanged.
    /// - Throws: `ProtocolViolation` when `player` is past the player count.
    private func requirePlayer(_ player: Int) throws -> Int {
        guard (0..<state.maximumClients).contains(player) else {
            throw ProtocolViolation("player \(player) is past maxclients \(state.maximumClients)")
        }
        return player
    }
}
