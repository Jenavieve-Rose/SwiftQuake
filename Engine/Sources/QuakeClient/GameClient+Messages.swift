// SPDX-License-Identifier: GPL-2.0-or-later
// Message handling follows id Software's WinQuake cl_parse.c (CL_ParseServerMessage).
import QuakeCommands

extension GameClient {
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

    private mutating func updateStat(_ index: Int, to value: Int) throws {
        if index == ClientStat.weapon.rawValue { try requireModel(value) }
        state.stats.set(index: index, to: value)
    }

    private mutating func startSound(_ sound: SoundStart) throws {
        try requireSound(sound.sound)
        // `CL_ParseStartSoundPacket` accepts entity numbers up to and including MAX_EDICTS.
        guard (0...Self.maximumEntities).contains(sound.entity) else {
            throw ProtocolViolation("sound on entity \(sound.entity)")
        }
        state.sounds.append(.start(sound))
    }

    private mutating func spawnStaticSound(_ sound: StaticSound) throws {
        try requireSound(sound.sound)
        state.staticSounds.append(sound)
    }

    private mutating func receiveServerTime(_ time: Float) throws {
        guard time.isFinite, time >= 0 else { throw ProtocolViolation("invalid server time \(time)") }
        state.previousServerTime = state.serverTime
        state.serverTime = Double(time)
    }

    private mutating func advanceSignOn(to stage: Int) throws {
        guard stage > signOn, stage <= Self.signedOn else {
            throw ProtocolViolation("received sign-on \(stage) when at \(signOn)")
        }
        signOn = stage
        replyToSignOn()
    }

    /// `Con_Printf`: text for the console and its notify lines.
    public mutating func appendPrinted(_ text: String) {
        state.printedText.append(text)
        state.printedCount += 1
        if state.printedText.count > 64 { state.printedText.removeFirst() }
    }

    private mutating func centerPrint(_ text: String) {
        state.centerText = text
        state.centerPrintTime = state.time
    }

    private mutating func endLevel(_ kind: IntermissionKind, text: String?) {
        state.intermission = kind
        state.completedTime = state.time
        if let text { centerPrint(text) }
    }

    private mutating func spawnTemporaryEntity(_ entity: TemporaryEntity) {
        let sound = effects.spawn(entity, time: state.time, random: &random)
        if let sound { state.sounds.append(.local(path: sound.path, origin: sound.origin)) }
    }

    // MARK: Checks that need the client's state

    func requireModel(_ index: Int) throws {
        let count = state.world?.models.count ?? 1
        guard (0..<count).contains(index) else { throw ProtocolViolation("model \(index) was not precached") }
    }

    func requireColormap(_ colormap: Int) throws {
        guard (0...state.maximumClients).contains(colormap) else {
            throw ProtocolViolation("colormap \(colormap) is past maxclients \(state.maximumClients)")
        }
    }

    private func requireSound(_ index: Int) throws {
        let count = state.world?.soundNames.count ?? 1
        guard (0..<count).contains(index) else { throw ProtocolViolation("sound \(index) was not precached") }
    }

    func requireEntity(_ entity: Int) throws -> Int {
        guard (0..<Self.maximumEntities).contains(entity) else {
            throw ProtocolViolation("entity \(entity) is out of range")
        }
        return entity
    }

    private func requirePlayer(_ player: Int) throws -> Int {
        guard (0..<state.maximumClients).contains(player) else {
            throw ProtocolViolation("player \(player) is past maxclients \(state.maximumClients)")
        }
        return player
    }
}
