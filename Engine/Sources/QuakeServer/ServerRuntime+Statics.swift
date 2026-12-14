// SPDX-License-Identifier: GPL-2.0-or-later
// Follows vkQuake 1.37's sv_main.c (SV_SendPrespawnBaselines, SV_SendPrespawnStatics, SV_SendAmbientSounds, the
// prespawn stages of SV_SendClientMessages, MSG_WriteStaticOrBaseLine) and host_cmd.c (Host_PreSpawn_f) for
// protocol 15.
import QuakeFoundation
import QuakeNetworking
import QuakeVM

/// How far vkQuake's prespawn has gone for one client (`sendsignon` and `signonidx`), under the extended profile.
///
/// The prespawn sends the level's baselines, static entities, ambient sounds and sign-on buffers to a joining
/// client, a few at a time as its message has room. The client's slot holds one of these from the client's
/// `prespawn` command until the last stage is flushed, and ``ServerRuntime/continuePrespawn(_:)`` advances it
/// each frame. Moving to a new stage resets ``index`` to 0.
///
/// ```swift
/// clients[index].prespawn = PrespawnProgress()  // starts at the baselines
/// ```
struct PrespawnProgress: Sendable, Equatable {
    /// The part of the level data being sent, in the order the stages run.
    ///
    /// ``ServerRuntime/continuePrespawn(_:)`` finishes one stage before it starts the next, and a stage may
    /// take several frames when the client's message fills up.
    enum Stage: Sendable, Equatable {
        /// The entity baselines.
        case baselines

        /// The static entities (`svc_spawnstatic`).
        case statics

        /// The ambient sounds (`svc_spawnstaticsound`).
        case ambients

        /// The sign-on buffers, ending with sign-on stage 2.
        case signon

        /// Everything is written; the stage ends once the message goes out (`PRESPAWN_FLUSH`).
        case flush
    }

    /// The stage the prespawn is in.
    var stage = Stage.baselines

    /// The next baseline, static, ambient sound or sign-on buffer to write.
    var index = 0
}

extension ServerRuntime {
    /// The baseline, static and ambient stages stop once the message passes its size less this.
    static let prespawnMargin = 128

    /// Writes one frame of vkQuake's prespawn to a client's message.
    ///
    /// It writes as many baselines, statics, ambient sounds and sign-on buffers as fit in the client's message,
    /// then sign-on stage 2. What doesn't fit waits for a later frame. Statics and ambient sounds beyond the
    /// client's model and sound limits are skipped. Only a local client gets several sign-on buffers in one
    /// frame. Does nothing if the client has no prespawn in progress.
    ///
    /// - Parameter index: The client's index in `clients`.
    mutating func continuePrespawn(_ index: Int) {
        guard var progress = clients[index].prespawn else { return }
        var message = clients[index].message
        let limits = clients[index].limits
        let messageSize = limits.reliableMessage
        let limit = messageSize - Self.prespawnMargin
        func nextStage(_ stage: PrespawnProgress.Stage) {
            progress = PrespawnProgress(stage: stage)
        }
        if progress.stage == .baselines {
            while progress.index < prespawnBaselines.count && message.count <= limit {
                message.writeBytes(prespawnBaselines[progress.index])
                progress.index += 1
            }
            if progress.index == prespawnBaselines.count { nextStage(.statics) }
        }
        if progress.stage == .statics {
            let statics = levelBuiltins.staticEntities
            while progress.index < statics.count && message.count <= limit {
                let state = statics[progress.index]
                progress.index += 1
                if Int(state.modelIndex) < limits.models && state != .null {
                    Self.writeStatic(state, to: &message)
                }
            }
            if progress.index == statics.count { nextStage(.ambients) }
        }
        if progress.stage == .ambients {
            let sounds = levelBuiltins.ambientSounds
            while progress.index < sounds.count && message.count <= limit {
                let sound = sounds[progress.index]
                progress.index += 1
                if sound.soundIndex < limits.sounds { Self.writeAmbient(sound, to: &message) }
            }
            if progress.index == sounds.count { nextStage(.signon) }
        }
        if progress.stage == .signon {
            let buffers = levelBuiltins.signonBuffers
            // Several buffers go at once only to a local client.
            let isLocal = clients[index].connection == .loopback
            while progress.index < buffers.count && message.count + buffers[progress.index].count <= messageSize {
                message.writeBytes(buffers[progress.index])
                progress.index += 1
                if !isLocal { break }
            }
            if progress.index == buffers.count && message.count + 2 < messageSize {
                message.write(ServerCommand.signOnNumber.rawValue)
                message.write(UInt8(2))
                nextStage(.flush)
            }
        }
        clients[index].message = message
        clients[index].prespawn = progress
    }

    /// Writes an `svc_spawnstatic` message in protocol 15.
    ///
    /// - Parameters:
    ///   - state: The static entity to describe.
    ///   - message: The message to append to.
    private static func writeStatic(_ state: StaticEntityState, to message: inout NetworkMessageWriter) {
        message.write(ServerCommand.spawnStatic.rawValue)
        message.write(UInt8(truncatingIfNeeded: state.modelIndex))
        message.write(UInt8(truncatingIfNeeded: state.frame))
        message.write(state.colormap)
        message.write(state.skin)
        for axis in 0..<3 {
            message.writeCoordinate(converting: state.origin[axis])
            message.writeAngle(converting: state.angles[axis])
        }
    }

    /// Writes an `svc_spawnstaticsound` message, with volume and attenuation clamped to a byte.
    ///
    /// - Parameters:
    ///   - sound: The ambient sound to describe.
    ///   - message: The message to append to.
    private static func writeAmbient(_ sound: AmbientSound, to message: inout NetworkMessageWriter) {
        message.write(ServerCommand.spawnStaticSound.rawValue)
        for axis in 0..<3 { message.writeCoordinate(converting: sound.origin[axis]) }
        message.write(UInt8(sound.soundIndex))
        message.write(UInt8(truncatingIfNeeded: min(max(sound.volume * 255, 0), 255).truncatedToInt32))
        message.write(UInt8(truncatingIfNeeded: min(max(sound.attenuation * 64, 0), 255).truncatedToInt32))
    }
}
