// SPDX-License-Identifier: GPL-2.0-or-later
// Feeds the mixer from client frames as WinQuake's client does: cl_parse.c starts and stops sounds as
// messages arrive (CL_ParseStartSoundPacket, CL_ParseStaticSound), cl_tent.c plays effect sounds, menu.c
// plays local ones (S_LocalSound), and host.c runs S_Update after the screen with the view's axes.
import Foundation
import QuakeAssets
import QuakeFoundation

/// The game's sound: the mixer, the sounds it has loaded, and which client frames it has already heard.
///
/// The client doesn't play sounds itself. It records what the server asked for in each ``RenderFrame``
/// (start, stop and static sounds), and the host hands every new frame to ``hear(_:frameTime:)``, which
/// starts those sounds on the ``mixer`` and moves the listener to the camera. Sound files are read from the
/// game's assets the first time a sound is named, converted to the mixer's rate and kept.
///
/// ```swift
/// var audio = GameAudio(assets: assets)
/// audio.playLocalSound("misc/menu1.wav")
/// let printed = audio.hear(frame, frameTime: 1.0 / 72)
/// ```
public struct GameAudio: Sendable {
    /// The mixer that holds the playing channels and paints them.
    public var mixer: SoundMixer

    /// The game's files, which sounds are read from.
    private let assets: GameAssets

    /// The converted sounds, by path under `sound/`.
    private var loaded: [String: MixerSound] = [:]

    /// The names that failed to load, so a missing file is looked for only once.
    private var unloadable: Set<String> = []

    /// The number of the last frame ``hear(_:frameTime:)`` handled, or `nil` before the first.
    private var lastFrameNumber: Int?

    /// The identity of the level whose sounds are playing, or `nil` when none are.
    private var level: UUID?

    /// How many of the level's static sounds have been given to the mixer.
    private var staticSoundsAdded = 0

    /// Creates the game's sound, with the water and sky ambients loaded.
    ///
    /// This follows `S_Init`: the ambient sounds `ambience/water1.wav` and `ambience/wind2.wav` are loaded
    /// up front, and the other two ambient slots stay empty.
    ///
    /// - Parameters:
    ///   - assets: The game's files, which sounds are read from.
    ///   - random: The random generator the mixer uses.
    public init(assets: GameAssets, random: QuakeRandomGenerator = QuakeRandomGenerator()) {
        self.assets = assets
        mixer = SoundMixer(random: random)
        mixer.ambientSounds = [sound(named: "ambience/water1.wav"), sound(named: "ambience/wind2.wav"), nil, nil]
    }

    /// Returns a sound under `sound/`, converted once and kept (`S_PrecacheSound` and `S_LoadSound`).
    ///
    /// A name that can't be read is remembered, and later calls return `nil` without trying again.
    ///
    /// - Parameter name: The path under `sound/`, such as `ambience/water1.wav`.
    /// - Returns: The converted sound, or `nil` if the file is missing or can't be read.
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

    /// Plays a sound the player hears at full volume, such as a menu click (`S_LocalSound`).
    ///
    /// The sound starts on the view entity, channel -1, at volume 1 and attenuation 1. A sound
    /// that can't be loaded is ignored.
    ///
    /// - Parameter name: The path under `sound/`.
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

    /// Starts what the frame's messages asked for, then moves the listener to the frame's view.
    ///
    /// A frame is heard once, however often it is drawn: a frame with the same number as the last is ignored.
    /// A frame from a different level stops every sound first. The listener's axes come from the camera's
    /// angles, and the ambient levels from the leaf the camera is in.
    ///
    /// - Parameters:
    ///   - frame: The frame the client just made.
    ///   - frameTime: The time since the last call, in seconds.
    /// - Returns: The console text the mixer printed, or an empty string.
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

    /// Updates the mixer with the listener at the origin and no level, as the host does before sign-on.
    ///
    /// - Parameter frameTime: The time since the last update, in seconds.
    public mutating func hearNothing(frameTime: Double) {
        mixer.update(listener: SoundListener(origin: .zero, right: .zero), ambientLevels: nil, frameTime: frameTime)
    }

    /// Starts, plays or stops one sound the client recorded.
    ///
    /// - Parameters:
    ///   - event: The sound event from the frame.
    ///   - world: The level, which names the sounds a start event refers to by number.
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

    /// Returns the sound a server precached under `index`.
    ///
    /// - Parameters:
    ///   - index: The sound's number in the level's sound list; 0 and numbers past the list have no sound.
    ///   - world: The level whose sound list is used.
    /// - Returns: The sound, or `nil` if the index is out of range or the sound can't be loaded.
    private mutating func mixerSound(at index: Int, in world: ClientWorld) -> MixerSound? {
        guard world.soundNames.indices.contains(index), index > 0 else { return nil }
        return sound(named: world.soundNames[index])
    }
}
