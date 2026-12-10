// SPDX-License-Identifier: GPL-2.0-or-later
// Channel allocation and spatialisation follow id Software's WinQuake snd_dma.c (SND_PickChannel,
// SND_Spatialize, S_StartSound, S_StopSound, S_StopAllSounds, S_StaticSound). The arithmetic keeps C's
// float and double steps so the mix matches the reference byte for byte.
import QuakeFoundation

/// Where the player hears from: the view origin and its axes. WinQuake pans with `right` alone; spatial
/// sound also needs which way is ahead and which is up.
public struct SoundListener: Sendable, Equatable {
    public var origin: SIMD3<Float>
    public var right: SIMD3<Float>
    public var forward: SIMD3<Float>
    public var up: SIMD3<Float>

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
public struct MixerSettings: Sendable, Equatable {
    /// `volume`: 0 to 1.
    public var volume: Float = 0.7
    /// `ambient_level` and `ambient_fade`.
    public var ambientLevel: Float = 0.3
    public var ambientFade: Float = 100
    /// `_snd_mixahead`: seconds painted ahead of the output.
    public var mixAhead: Float = 0.1

    public init() {}
}

/// WinQuake's software mixer: 8 entity channels, 4 ambient channels and up to 116 static ones, painted
/// into 16-bit stereo at 11,025 samples a second.
public struct SoundMixer: Sendable {
    public static let sampleRate = 11025
    /// `NUM_AMBIENTS`, `MAX_DYNAMIC_CHANNELS` and `MAX_CHANNELS`.
    static let ambientChannelCount = 4
    static let dynamicChannelCount = 8
    static let maximumChannels = EngineProfile.classic.limits.soundChannels.capacity
    static var firstStaticChannel: Int { ambientChannelCount + dynamicChannelCount }
    /// `sound_nominal_clip_dist`.
    static let nominalClipDistance = 1000.0

    public var settings = MixerSettings()
    /// Paint times are in sample frames from when the mixer started (`paintedtime`).
    public internal(set) var paintedTime = 0
    /// The sounds the ambient channels play: water and sky; slime and lava have none.
    public var ambientSounds: [MixerSound?] = [nil, nil, nil, nil]
    /// The player's entity, whose own sounds are never panned (`cl.viewentity`).
    public var viewEntity = 0
    var channels = [MixerChannel](repeating: MixerChannel(), count: Self.maximumChannels)
    /// Channels in use: the dynamic and ambient ones, then the statics (`total_channels`).
    var channelCount = Self.firstStaticChannel
    var listener = SoundListener()
    /// Staggers a sound started on two channels at once; separate from the game's generator so sound
    /// never changes the game's random choices.
    var random: QuakeRandomGenerator
    /// The mix of one block (`paintbuffer`), kept to avoid reallocating.
    var paintBuffer = [SIMD2<Int32>](repeating: .zero, count: Self.paintBufferSize)
    var output = [Int16](repeating: 0, count: Self.paintBufferSize * 2)
    static let paintBufferSize = 512
    /// Spatial sound's voices: none in WinQuake's own stereo mix.
    var voices: [SpatialVoice] = []
    var voiceBuffers: [[SIMD2<Int32>]] = []
    var voiceOutput = [Int16](repeating: 0, count: Self.paintBufferSize)

    public init(random: QuakeRandomGenerator = QuakeRandomGenerator()) {
        self.random = random
    }

    /// The channels currently making sound, for diagnostics.
    public var audibleChannelCount: Int {
        channels.prefix(channelCount).count { $0.sound != nil && ($0.leftVolume != 0 || $0.rightVolume != 0) }
    }

    /// S_StartSound: `volume` 0–1 and `attenuation` 0–4 as the server sent them.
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

    /// S_StopSound. WinQuake searches the first eight channels, the ambients among them.
    public mutating func stopSound(entity: Int, channel entityChannel: Int) {
        guard
            let index = channels.prefix(Self.dynamicChannelCount).firstIndex(where: {
                $0.entity == entity && $0.entityChannel == entityChannel
            })
        else { return }
        channels[index].end = 0
        channels[index].sound = nil
    }

    /// S_StopAllSounds: every channel is cleared and the statics forgotten.
    public mutating func stopAllSounds() {
        channelCount = Self.firstStaticChannel
        channels = [MixerChannel](repeating: MixerChannel(), count: Self.maximumChannels)
    }

    /// S_StaticSound: a looping sound fixed in the world, `volume` 0–255 and `attenuation` 0–255 as the
    /// server sent them (the mixer divides it by 64).
    /// Returns a console message when it cannot play.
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

    // SND_PickChannel: the same entity's channel, else the one closest to ending; the player's own
    // sounds are not cut off by other entities.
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

    /// SND_Spatialize: volume falls off with distance and pans with the listener's right axis. With spatial
    /// voices, a sound in the world keeps the distance falloff but is not panned: its voice places it.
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

    /// WinQuake's own panning.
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
