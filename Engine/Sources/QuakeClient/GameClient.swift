// SPDX-License-Identifier: GPL-2.0-or-later
// The client half of a host frame, after id Software's WinQuake cl_main.c, cl_parse.c and host.c.
import QuakeAssets
import QuakeCommands
import QuakeFoundation

/// A NetQuake protocol 15 client: it applies server messages and turns the result into `RenderFrame`s.
///
/// Each host frame calls `beginFrame(delta:)`, then `receive(_:observer:)` for every message that arrived, then
/// `makeFrame()`. The client owns the random generator that WinQuake's host and client effects share.
public struct GameClient: Sendable {
    /// Entity numbers run below this (`MAX_EDICTS`).
    public static let maximumEntities = EngineProfile.classic.limits.clientEntities.capacity
    /// The sign-on stage at which the client is in the game (`SIGNONS`).
    public static let signedOn = 4

    /// A message the client could not apply, with where it started in its datagram.
    public struct MessageFailure: Error, Sendable, CustomStringConvertible {
        public let offset: Int
        public let commandName: String
        public let reason: String

        public var description: String { "\(commandName) at byte \(offset): \(reason)" }
    }

    /// Where the client's messages come from, which decides how it paces and smooths them.
    public enum MessageSource: Sendable, Equatable {
        /// A recording played at its own speed.
        case demo
        /// A recording played as fast as possible, one record per frame.
        case timedemo
        /// A server in the same process, which needs no smoothing.
        case localServer
        case remoteServer
    }

    let assets: GameAssets
    public internal(set) var source: MessageSource
    var state = ClientState()
    var effects = EffectsSystem()
    var view = ViewCalculator()
    var commands = CommandBuffer()
    var levelCount = 0
    /// The pitch and yaw the mouse has turned the view by since the last frame was made.
    var mouseTurn = SIMD2<Float>.zero

    /// The sign-on stage, 0 to `signedOn` (`cls.signon`). It survives level changes, as in WinQuake.
    public internal(set) var signOn = 0
    public internal(set) var isDisconnected = false
    /// Host frames run so far (`host_framecount`).
    public internal(set) var frameNumber = 0
    /// WinQuake's one `rand()`. A host running a local server shares it with the server.
    public var random = QuakeRandomGenerator()
    /// The profile the local server chose for the level, so the client decodes the map the same way; `nil` for a
    /// server over the network, whose maps load classic unless only the extended rules read them.
    public var levelProfile: EngineProfile?
    /// vkQuake's per-frame particle draws, made under the extended profile (ledger L16).
    var scriptedParticleClock = ScriptedParticleClock()
    /// The name and color the client signs on with.
    public var identity = PlayerIdentity()
    /// The reliable message being built for the server (`cls.message`).
    var outgoing = NetworkMessageWriter()
    /// How far down the console reaches, in 200-line screen units; it slides up once the game starts.
    public internal(set) var consoleHeight: Float = 200
    /// `key_dest == key_console`: the player has the console down.
    public var isConsoleOpen = false

    public init(assets: GameAssets, source: MessageSource) {
        self.assets = assets
        self.source = source
    }

    /// Whether entities move smoothly between server messages (`CL_LerpPoint`: not in timedemo or local play).
    var interpolatesMotion: Bool { source == .demo || source == .remoteServer }
    /// Whether the view turns as the recording turned (`cls.demoplayback`).
    var usesRecordedAngles: Bool { source == .demo || source == .timedemo }

    public var world: ClientWorld? { state.world }
    public var time: Double { state.time }
    public var serverTime: Double { state.serverTime }
    public var previousServerTime: Double { state.previousServerTime }
    public var isSignedOn: Bool { signOn == Self.signedOn }
    public var viewEntity: Int { state.viewEntity }
    /// The 64 light style patterns, one letter per tenth of a second.
    public var lightStyles: [String] { state.lightStyles }
    /// `cl.stats`.
    public var stats: ClientStats { state.stats }
    /// `svc_cdtrack`: the music track the level asked for, and the one to loop after it (0 for none).
    public var musicTrack: (track: Int, loop: Int) { (state.cdTrack, state.loopTrack) }
    /// `cl.intermission != 0`.
    public var isAtIntermission: Bool { state.intermission != nil }

    /// Starts a host frame: draws the per-frame random number, runs queued console commands and advances time.
    public mutating func beginFrame(delta: Double) {
        startFrame()
        runCommands()
        state.oldTime = state.time
        state.time += delta
        state.sounds.removeAll(keepingCapacity: true)
    }

    /// Records the view angles a demo record carries (`cl.mviewangles`).
    public mutating func receiveRecordedAngles(_ angles: SIMD3<Float>) {
        state.previousRecordedAngles = state.latestRecordedAngles
        state.latestRecordedAngles = angles
    }

    /// Applies every message in one datagram. `observer` sees each message's byte range and command byte.
    ///
    /// Stops early on `svc_disconnect`. Throws `MessageFailure` naming the message that could not be applied.
    public mutating func receive(
        _ datagram: [UInt8],
        observer: (_ start: Int, _ end: Int, _ commandByte: UInt8) -> Void = { _, _, _ in }
    ) throws(MessageFailure) {
        var parser = ServerMessageParser(datagram)
        state.isOnGround = false  // Unless the server says otherwise this frame.
        while !parser.isAtEnd && !isDisconnected {
            let start = parser.offset
            let commandName = Self.name(ofCommandByte: datagram[start])
            do {
                let element = try parser.next()
                try apply(element.message)
                observer(start, parser.offset, element.commandByte)
            } catch let failure as ProtocolViolation {
                throw MessageFailure(offset: start, commandName: commandName, reason: failure.reason)
            } catch {
                throw MessageFailure(offset: start, commandName: commandName, reason: String(describing: error))
            }
        }
    }

    private static func name(ofCommandByte commandByte: UInt8) -> String {
        if commandByte & ServerCommand.entityUpdateMarker != 0 { return "entity update" }
        return ServerCommand(rawValue: commandByte)?.protocolName ?? "command \(commandByte)"
    }

    /// Counts a host frame and draws its random number: `_Host_Frame` calls rand() every frame
    /// "to keep the random time dependent".
    public mutating func startFrame() {
        frameNumber += 1
        _ = random.next()
    }

    private mutating func runCommands() {
        while let line = commands.removeNextLine() {
            // Other console commands belong to the host, not the client.
            runConsoleCommand(CommandTokenizer.words(in: line))
        }
    }

    /// Runs a console command the client owns: `bf`, `reconnect` or `v_cshift`. Returns `false`
    /// for any other command.
    @discardableResult
    public mutating func runConsoleCommand(_ words: [String]) -> Bool {
        switch words.first?.lowercased() {
        case "bf": state[shift: .bonus] = PaletteBlender.bonusFlash
        case "reconnect": signOn = 0
        case "v_cshift": view.setEmptyShift(words: words.dropFirst())
        default: return false
        }
        return true
    }
}
