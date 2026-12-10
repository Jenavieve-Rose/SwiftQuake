// SPDX-License-Identifier: GPL-2.0-or-later
// Feeds the mixer from client frames as WinQuake's client does: cl_parse.c starts and stops sounds as
// messages arrive (CL_ParseStartSoundPacket, CL_ParseStaticSound), cl_tent.c plays effect sounds, menu.c
// plays local ones (S_LocalSound), and host.c runs S_Update after the screen with the view's axes.
import Foundation
import QuakeAssets
import QuakeFoundation

/// The game's sound: the mixer, the sounds it has loaded, and which client frames it has already heard.
public struct GameAudio: Sendable {
    public var mixer: SoundMixer
    private let assets: GameAssets
    private var loaded: [String: MixerSound] = [:]
    private var unloadable: Set<String> = []
    private var lastFrameNumber: Int?
    private var level: UUID?
    private var staticSoundsAdded = 0

    /// S_Init: the water and sky ambients are loaded up front.
    public init(assets: GameAssets, random: QuakeRandomGenerator = QuakeRandomGenerator()) {
        self.assets = assets
        mixer = SoundMixer(random: random)
        mixer.ambientSounds = [sound(named: "ambience/water1.wav"), sound(named: "ambience/wind2.wav"), nil, nil]
    }

    /// S_PrecacheSound and S_LoadSound: a sound under `sound/`, converted once and kept.
    public mutating func sound(named name: String) -> MixerSound? {
        if let sound = loaded[name] { return sound }
        guard !unloadable.contains(name), let effect = try? assets.sound(at: "sound/" + name) else {
            unloadable.insert(name)
            return nil
        }
        let sound = MixerSound(name: name, effect: effect, mixerRate: SoundMixer.sampleRate)
        loaded[name] = sound
        return sound
    }

    /// S_LocalSound: a sound the player hears at full volume, such as a menu click.
    public mutating func playLocalSound(_ name: String) {
        mixer.startSound(
            sound(named: name), entity: mixer.viewEntity, channel: -1, origin: .zero, volume: 1, attenuation: 1)
    }

    /// Stops everything, as disconnecting does (`S_StopAllSounds (true)`).
    public mutating func stopAll() {
        mixer.stopAllSounds()
        level = nil
        staticSoundsAdded = 0
    }

    /// Starts what the frame's messages asked for, then moves the listener to the frame's view. A frame is
    /// heard once, however often it is drawn. Returns the console text the mixer printed.
    public mutating func hear(_ frame: RenderFrame, frameTime: Double) -> String {
        guard frame.number != lastFrameNumber else { return "" }
        lastFrameNumber = frame.number
        if frame.world.identity != level {
            stopAll()
            level = frame.world.identity
        }
        mixer.viewEntity = frame.hud.viewEntity
        var output = ""
        for sound in frame.staticSounds.dropFirst(staticSoundsAdded) {
            let effect = mixerSound(at: sound.sound, in: frame.world)
            output +=
                mixer.addStaticSound(
                    effect, origin: sound.origin, volume: Float(sound.volume), attenuation: sound.attenuation * 64)
                ?? ""
        }
        staticSoundsAdded = frame.staticSounds.count
        for event in frame.sounds { play(event, world: frame.world) }
        let axes = CMath.angleVectors(frame.camera.angles)
        let leaf = frame.world.map.leafIndex(containing: frame.camera.origin)
        let levels = frame.world.map.leaves.indices.contains(leaf) ? frame.world.map.leaves[leaf].ambientLevels : nil
        mixer.update(
            listener: SoundListener(
                origin: frame.camera.origin, right: axes.right, forward: axes.forward, up: axes.up),
            ambientLevels: levels,
            frameTime: frameTime)
        return output
    }

    /// The listener at the origin with no level, as the host updates sound before sign-on.
    public mutating func hearNothing(frameTime: Double) {
        mixer.update(listener: SoundListener(origin: .zero, right: .zero), ambientLevels: nil, frameTime: frameTime)
    }

    private mutating func play(_ event: SoundEvent, world: ClientWorld) {
        switch event {
        case .start(let start):
            mixer.startSound(
                mixerSound(at: start.sound, in: world), entity: start.entity, channel: start.channel,
                origin: start.origin, volume: Float(Double(start.volume) / 255), attenuation: start.attenuation)
        case .local(let path, let origin):
            // cl_tent.c plays effect sounds on entity -1, channel 0.
            mixer.startSound(sound(named: path), entity: -1, channel: 0, origin: origin, volume: 1, attenuation: 1)
        case .stop(let entity, let channel):
            mixer.stopSound(entity: entity, channel: channel)
        }
    }

    private mutating func mixerSound(at index: Int, in world: ClientWorld) -> MixerSound? {
        guard world.soundNames.indices.contains(index), index > 0 else { return nil }
        return sound(named: world.soundNames[index])
    }
}
