// SPDX-License-Identifier: GPL-2.0-or-later
// Channel allocation and spatialisation follow id Software's WinQuake snd_dma.c (SND_PickChannel,
// SND_Spatialize, S_StartSound, S_StopSound, S_StopAllSounds, S_StaticSound). The arithmetic keeps C's
// float and double steps so the mix matches the reference byte for byte.
import QuakeFoundation

/// Where the player hears from: the view origin and its axes.
///
/// WinQuake pans with `right` alone; spatial sound also needs which way is ahead and which is up. The
/// defaults are the axes of a listener at the origin with zero angles. The game gives the mixer a new
/// listener each frame through ``SoundMixer/update(listener:ambientLevels:frameTime:)``.
///
/// ```swift
/// let listener = SoundListener(origin: camera.origin, right: axes.right, forward: axes.forward, up: axes.up)
/// mixer.update(listener: listener, ambientLevels: levels, frameTime: frameTime)
/// ```
public struct SoundListener: Sendable, Equatable {
    /// The listener's position in the world.
    public var origin: SIMD3<Float>

    /// The unit vector to the listener's right, which the mixer pans against.
    public var right: SIMD3<Float>

    /// The unit vector the listener faces.
    public var forward: SIMD3<Float>

    /// The unit vector above the listener.
    public var up: SIMD3<Float>

    /// Creates a listener from a position and a set of axes.
    ///
    /// - Parameters:
    ///   - origin: The listener's position in the world.
    ///   - right: The unit vector to the listener's right.
    ///   - forward: The unit vector the listener faces.
    ///   - up: The unit vector above the listener.
    public init(
        origin: SIMD3<Float> = .zero, right: SIMD3<Float> = [0, -1, 0], forward: SIMD3<Float> = [1, 0, 0],
        up: SIMD3<Float> = [0, 0, 1]
    ) {
        self.origin = origin
        self.right = right
        self.forward = forward
        self.up = up
    }
}

/// The console variables the mixer reads.
///
/// The defaults are WinQuake's stock values. The host copies the live console variables into the mixer's
/// ``SoundMixer/settings`` before it updates and paints.
///
/// ```swift
/// var settings = MixerSettings()
/// settings.volume = 0.5
/// mixer.settings = settings
/// ```
public struct MixerSettings: Sendable, Equatable {
    /// The master volume (`volume`), from 0 for silence to 1 for full.
    public var volume: Float = 0.7

    /// The loudest an ambient sound gets (`ambient_level`), as a fraction of each ambient's level.
    public var ambientLevel: Float = 0.3

    /// How fast an ambient sound fades toward its target volume (`ambient_fade`), in volume steps a second.
    public var ambientFade: Float = 100

    /// How far ahead of the output the mixer paints (`_snd_mixahead`), in seconds.
    public var mixAhead: Float = 0.1

    /// Creates the settings with WinQuake's stock values.
    public init() {}
}

/// WinQuake's software mixer: 8 entity channels, 4 ambient channels and up to 116 static ones, painted
/// into 16-bit stereo at 11,025 samples a second.
///
/// The mixer owns the channel table of `snd_dma.c`. The game starts sounds with
/// ``startSound(_:entity:channel:origin:volume:attenuation:)`` and
/// ``addStaticSound(_:origin:volume:attenuation:)``, calls ``update(listener:ambientLevels:frameTime:)``
/// once a frame to pan the channels, and calls ``paint(soundTime:capacity:into:)`` to mix ahead of the
/// output into a ``MixedAudioSink``. Channels 0 to 3 are the ambients, 4 to 11 the entity channels, and the
/// rest are static sounds in the order the level added them. With spatial voices on (see
/// ``setSpatialVoices(_:)``) the loudest world sounds get their own mono voice instead of being panned.
///
/// ```swift
/// var mixer = SoundMixer()
/// mixer.startSound(sound, entity: 1, channel: 0, origin: origin, volume: 1, attenuation: 1)
/// mixer.update(listener: listener, ambientLevels: nil, frameTime: 0.014)
/// mixer.paint(soundTime: playing, capacity: 4096, into: &sink)
/// ```
public struct SoundMixer: Sendable {
    /// The mixer's output rate, in sample frames a second.
    public static let sampleRate = 11025

    /// The number of ambient channels (`NUM_AMBIENTS`): water, sky, slime and lava.
    static let ambientChannelCount = 4

    /// The number of channels entities start sounds on (`MAX_DYNAMIC_CHANNELS`).
    static let dynamicChannelCount = 8

    /// The size of the channel table: WinQuake's 128 (`MAX_CHANNELS`).
    ///
    /// The mixer uses the classic profile's value for every level, including one under the extended profile.
    static let maximumChannels = EngineProfile.classic.limits.soundChannels.capacity

    /// The index of the first static channel, after the ambients and the dynamic channels.
    static var firstStaticChannel: Int { ambientChannelCount + dynamicChannelCount }

    /// The distance at which attenuation 1 silences a sound, in world units (`sound_nominal_clip_dist`).
    static let nominalClipDistance = 1000.0

    /// The console variables the mixer reads each time it updates and paints.
    public var settings = MixerSettings()

    /// Paint times are in sample frames from when the mixer started (`paintedtime`).
    public internal(set) var paintedTime = 0
    /// The sounds the ambient channels play: water and sky; slime and lava have none.
    public var ambientSounds: [MixerSound?] = [nil, nil, nil, nil]
    /// The player's entity, whose own sounds are never panned (`cl.viewentity`).
    public var viewEntity = 0

    /// The channel table: ambients, then dynamic channels, then statics (`channels`).
    var channels = [MixerChannel](repeating: MixerChannel(), count: Self.maximumChannels)
    /// Channels in use: the dynamic and ambient ones, then the statics (`total_channels`).
    var channelCount = Self.firstStaticChannel

    /// Where the player hears from, as of the last ``update(listener:ambientLevels:frameTime:)``.
    var listener = SoundListener()
    /// Staggers a sound started on two channels at once; separate from the game's generator so sound
    /// never changes the game's random choices.
    var random: QuakeRandomGenerator
    /// The mix of one block (`paintbuffer`), kept to avoid reallocating.
    var paintBuffer = [SIMD2<Int32>](repeating: .zero, count: Self.paintBufferSize)

    /// The block of 16-bit stereo samples handed to the sink, left then right for each sample frame.
    var output = [Int16](repeating: 0, count: Self.paintBufferSize * 2)

    /// The number of sample frames the mixer paints in one block.
    static let paintBufferSize = 512

    /// Spatial sound's voices: none in WinQuake's own stereo mix.
    var voices: [SpatialVoice] = []

    /// Each voice's mix of the current block, as a left and right pair for each sample frame.
    var voiceBuffers: [[SIMD2<Int32>]] = []

    /// The block of 16-bit mono samples handed to the sink for one voice.
    var voiceOutput = [Int16](repeating: 0, count: Self.paintBufferSize)

    /// Creates a mixer with every channel free.
    ///
    /// - Parameter random: The generator that staggers sounds started twice at once. It should be separate
    ///   from the game's, so that sound never changes the game's random choices.
    public init(random: QuakeRandomGenerator = QuakeRandomGenerator()) {
        self.random = random
    }

    /// The channels currently making sound, for diagnostics.
    public var audibleChannelCount: Int {
        channels.prefix(channelCount).count { $0.sound != nil && ($0.leftVolume != 0 || $0.rightVolume != 0) }
    }

    /// Starts a sound on an entity's channel (`S_StartSound`).
    ///
    /// The sound replaces the one already playing on the same entity and channel, or else takes the free
    /// channel closest to finishing; the player's own sounds are never cut off by other entities. A sound
    /// that would be silent when started is recorded but doesn't play. A sound that starts at the same
    /// moment as another copy of itself begins up to a tenth of a second in, so the two don't cancel.
    ///
    /// ```swift
    /// mixer.startSound(sound, entity: 1, channel: 2, origin: [128, 64, 24], volume: 1, attenuation: 1)
    /// ```
    ///
    /// - Parameters:
    ///   - sound: The sound to play, or `nil` to do nothing.
    ///   - entity: The entity that makes the sound.
    ///   - entityChannel: The entity's own channel number. 0 never replaces another sound and -1 replaces
    ///     any of the entity's sounds.
    ///   - origin: Where the sound comes from in the world.
    ///   - volume: The sound's volume, from 0 to 1.
    ///   - attenuation: How quickly the sound fades with distance, from 0 for no fade to 4.
    public mutating func startSound(
        _ sound: MixerSound?, entity: Int, channel entityChannel: Int, origin: SIMD3<Float>, volume: Float,
        attenuation: Float
    ) {
        guard let sound, let index = pickChannel(entity: entity, entityChannel: entityChannel) else { return }
        var channel = MixerChannel()
        channel.origin = origin
        channel.distanceMultiplier = Float(Double(attenuation) / Self.nominalClipDistance)
        channel.masterVolume = Int(volume * 255)
        channel.entity = entity
        channel.entityChannel = entityChannel
        spatialize(&channel)
        guard channel.leftVolume != 0 || channel.rightVolume != 0 else {
            channels[index] = channel
            return
        }
        channel.sound = sound
        channel.end = paintedTime + sound.length
        // A sound already starting on another channel: begin this one up to a tenth of a second in.
        let dynamic = Self.ambientChannelCount..<Self.firstStaticChannel
        if dynamic.contains(where: { $0 != index && channels[$0].sound === sound && channels[$0].position == 0 }) {
            var skip = random.next() % Int(0.1 * Double(Self.sampleRate))
            // WinQuake compares the offset with the end time, not the length.
            if skip >= channel.end { skip = channel.end - 1 }
            channel.position += skip
            channel.end -= skip
        }
        channels[index] = channel
    }

    /// Stops the sound an entity has on a channel (`S_StopSound`).
    ///
    /// WinQuake searches the first eight channels, so the ambients are among them and the last four
    /// entity channels are not.
    ///
    /// - Parameters:
    ///   - entity: The entity that made the sound.
    ///   - entityChannel: The entity's channel number.
    public mutating func stopSound(entity: Int, channel entityChannel: Int) {
        guard
            let index = channels.prefix(Self.dynamicChannelCount).firstIndex(where: {
                $0.entity == entity && $0.entityChannel == entityChannel
            })
        else { return }
        channels[index].end = 0
        channels[index].sound = nil
    }

    /// Clears every channel and forgets the static sounds (`S_StopAllSounds`).
    public mutating func stopAllSounds() {
        channelCount = Self.firstStaticChannel
        channels = [MixerChannel](repeating: MixerChannel(), count: Self.maximumChannels)
    }

    /// Adds a looping sound fixed in the world (`S_StaticSound`).
    ///
    /// The sound takes the next free static channel, which stays until ``stopAllSounds()``. The sound must
    /// loop, or it isn't added.
    ///
    /// ```swift
    /// if let message = mixer.addStaticSound(torch, origin: origin, volume: 255, attenuation: 64) {
    ///     console.print(message)
    /// }
    /// ```
    ///
    /// - Parameters:
    ///   - sound: The looping sound, or `nil` to do nothing.
    ///   - origin: Where the sound comes from in the world.
    ///   - volume: The sound's volume, from 0 to 255, as the server sent it.
    ///   - attenuation: How quickly the sound fades with distance, from 0 to 255, as the server sent it.
    ///     The mixer divides it by 64.
    /// - Returns: A console message when the sound can't play, or `nil` when it was added.
    @discardableResult
    public mutating func addStaticSound(
        _ sound: MixerSound?, origin: SIMD3<Float>, volume: Float, attenuation: Float
    ) -> String? {
        guard let sound else { return nil }
        guard channelCount < Self.maximumChannels else { return "total_channels == MAX_CHANNELS\n" }
        let index = channelCount
        channelCount += 1
        guard sound.loopStart != nil else { return "Sound \(sound.name) not looped\n" }
        var channel = MixerChannel()
        channel.sound = sound
        channel.origin = origin
        channel.masterVolume = Int(volume)
        channel.distanceMultiplier = Float(Double(attenuation / 64) / Self.nominalClipDistance)
        channel.end = paintedTime + sound.length
        spatialize(&channel)
        channels[index] = channel
        return nil
    }

    /// Chooses the channel a new sound takes (`SND_PickChannel`).
    ///
    /// It is the same entity's channel, else the one closest to ending; the player's own sounds are not
    /// cut off by other entities. The chosen channel's sound is cleared.
    ///
    /// - Parameters:
    ///   - entity: The entity starting the sound.
    ///   - entityChannel: The entity's channel number.
    /// - Returns: The index of the channel to use, or `nil` when none can be taken.
    private mutating func pickChannel(entity: Int, entityChannel: Int) -> Int? {
        var chosen: Int?
        var lifeLeft = Int(Int32.max)
        for index in Self.ambientChannelCount..<Self.firstStaticChannel {
            let channel = channels[index]
            if entityChannel != 0, channel.entity == entity,
                channel.entityChannel == entityChannel || entityChannel == -1
            {
                chosen = index
                break
            }
            if channel.entity == viewEntity, entity != viewEntity, channel.sound != nil { continue }
            if channel.end - paintedTime < lifeLeft {
                lifeLeft = channel.end - paintedTime
                chosen = index
            }
        }
        if let chosen { channels[chosen].sound = nil }
        return chosen
    }

    /// Sets a channel's left and right volumes from where it is (`SND_Spatialize`).
    ///
    /// Volume falls off with distance and pans with the listener's right axis. With spatial voices, a
    /// sound in the world keeps the distance falloff but is not panned: its voice places it. The
    /// player's own sounds play at full volume in both ears.
    ///
    /// - Parameter channel: The channel to update; its volumes and ``MixerChannel/isPositional`` are set.
    func spatialize(_ channel: inout MixerChannel) {
        if channel.entity == viewEntity {
            channel.leftVolume = channel.masterVolume
            channel.rightVolume = channel.masterVolume
            channel.isPositional = false
            return
        }
        guard !voices.isEmpty else {
            pan(&channel)
            return
        }
        let length = CMath.length(channel.origin - listener.origin)
        let distance = Double(length * channel.distanceMultiplier)
        let volume = max(Int(Float(channel.masterVolume) * Float(1.0 - distance)), 0)
        channel.leftVolume = volume
        channel.rightVolume = volume
        channel.isPositional = true
    }

    /// Pans a channel as WinQuake does, by the dot product of the sound's direction and the listener's
    /// right axis.
    ///
    /// - Parameter channel: The channel whose left and right volumes are set.
    func pan(_ channel: inout MixerChannel) {
        var source = channel.origin - listener.origin
        let length = CMath.length(source)
        if length != 0 {
            let inverse = 1 / length
            source = SIMD3(source.x * inverse, source.y * inverse, source.z * inverse)
        }
        let distance = length * channel.distanceMultiplier
        let dot = CMath.dot(listener.right, source)
        let rightScale = Float(1.0 + Double(dot))
        let leftScale = Float(1.0 - Double(dot))
        let master = Float(channel.masterVolume)
        channel.rightVolume = max(Int(master * Float((1.0 - Double(distance)) * Double(rightScale))), 0)
        channel.leftVolume = max(Int(master * Float((1.0 - Double(distance)) * Double(leftScale))), 0)
    }
}
