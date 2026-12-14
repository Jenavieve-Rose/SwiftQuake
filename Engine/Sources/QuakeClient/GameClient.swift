// SPDX-License-Identifier: GPL-2.0-or-later
// The client half of a host frame, after id Software's WinQuake cl_main.c, cl_parse.c and host.c.
import QuakeAssets
import QuakeCommands
import QuakeFoundation

/// A NetQuake protocol 15 client that applies server messages and turns the result into render frames.
///
/// A host or a demo player owns one client and drives it once every host frame:
///
/// 1. ``beginFrame(delta:)`` counts the frame, runs the console commands the server sent and advances the
///    clock. A host that has a server to run between those steps calls ``startFrame()`` and
///    ``advanceTime(by:)`` itself instead.
/// 2. ``receive(_:observer:)`` applies every message of each datagram that arrived. The messages change
///    the client's state for the level: its entities, statistics, sounds and effects.
/// 3. ``makeFrame(delta:pitchDrift:)`` places the entities and the camera and returns a ``RenderFrame``,
///    the snapshot that renderers and audio read.
///
/// Everything the client knows about the level is cleared when the server starts a new one. What lasts
/// longer is stored on the client itself: the sign-on stage (``signOn``), the frame count
/// (``frameNumber``), the player's ``identity`` and the random generator that WinQuake's host and client
/// effects share (``random``).
///
/// ``levelProfile`` selects the limits and the rules for a level. A host that runs a local server sets it
/// before the level starts. Under the extended profile the client takes vkQuake's larger limits on
/// entities and effects, and draws the random numbers that vkQuake's scripted particles draw.
///
/// ```swift
/// var client = GameClient(assets: assets, source: .demo)
/// client.beginFrame(delta: delta)
/// client.receiveRecordedAngles(record.viewAngles)
/// try client.receive(record.datagram)
/// let frame = try client.makeFrame(delta: delta)
/// ```
public struct GameClient: Sendable {
    /// The number of entities a server may have under WinQuake's limits: 600 (`MAX_EDICTS`).
    ///
    /// Every entity number is below it, except in a level under the extended profile, which may have 32,000
    /// entities. The level's own limit is ``entityCapacity``.
    public static let maximumEntities = EngineProfile.classic.limits.clientEntities.capacity

    /// The sign-on stage at which the client is in the game (`SIGNONS`).
    public static let signedOn = 4

    /// A message the client couldn't apply, with where it started in its datagram.
    ///
    /// ``GameClient/receive(_:observer:)`` throws one when a message is cut short, names something out of
    /// range or arrives out of order. A caller that knows where the datagram came from adds that to the
    /// report: the demo player turns the failure into a `MalformedDataError` with the record and the file
    /// offset.
    ///
    /// ```swift
    /// do {
    ///     try client.receive(record.datagram)
    /// } catch {
    ///     print("\(error.commandName) at byte \(error.offset): \(error.reason)")
    /// }
    /// ```
    public struct MessageFailure: Error, Sendable, CustomStringConvertible {
        /// The offset of the message's command byte from the start of the datagram, in bytes.
        public let offset: Int

        /// The name of the message's command, for diagnostics.
        ///
        /// This is WinQuake's name for the command, such as `svc_serverinfo`; `entity update` for a
        /// compact entity update; or `command` and the byte's value when the byte isn't a command.
        public let commandName: String

        /// The reason the message couldn't be applied.
        public let reason: String

        public var description: String { "\(commandName) at byte \(offset): \(reason)" }
    }

    /// The origin of a client's messages, which decides how the client paces and smooths them.
    ///
    /// The source is chosen when the client is made, and ``GameClient/connect(to:)`` changes it. It
    /// decides two things: whether entities move smoothly between messages (`CL_LerpPoint`), and whether
    /// the view turns as a recording turned or as the player turns it.
    public enum MessageSource: Sendable, Equatable {
        /// A recording played at its own speed, with motion smoothed between its records.
        case demo

        /// A recording played as fast as possible, one record per frame, with no smoothing.
        case timedemo

        /// A server in the same process, which needs no smoothing.
        case localServer

        /// A server reached over the network, with motion smoothed between its messages.
        case remoteServer
    }

    /// The game files the client loads levels from, with the palette it tints.
    let assets: GameAssets

    /// The origin of the client's messages.
    public internal(set) var source: MessageSource

    /// Everything the client knows about the current level, cleared when a new level starts.
    var state = ClientState()

    /// The particles, dynamic lights and beams in the level.
    var effects = EffectsSystem()

    /// The calculator that places the camera and the view weapon, and blends the palette tints.
    var view = ViewCalculator()

    /// The console text the server sent with `svc_stufftext` that hasn't been run yet.
    ///
    /// ``beginFrame(delta:)`` runs the lines the client owns and drops the rest. A host that runs console
    /// commands itself takes the text with ``takeStuffedText()`` instead.
    var commands = CommandBuffer()

    /// The number of levels the client has started, which numbers each ``ClientWorld`` from 1.
    var levelCount = 0

    /// The pitch and yaw the mouse has turned the view by since the last frame was made, in degrees.
    var mouseTurn = SIMD2<Float>.zero

    /// The sign-on stage, from 0 to ``signedOn`` (`cls.signon`).
    ///
    /// The server raises the stage with `svc_signonnum`, and the first entity update completes it. As in
    /// WinQuake, a new level doesn't reset the stage by itself: the `reconnect` command, ``reset()`` and
    /// ``connect(to:)`` do.
    public internal(set) var signOn = 0

    /// A Boolean value that indicates whether the server has ended the connection with `svc_disconnect`.
    ///
    /// Once it is `true`, ``receive(_:observer:)`` applies nothing more until ``connect(to:)`` clears it.
    public internal(set) var isDisconnected = false

    /// The number of host frames run so far (`host_framecount`).
    public internal(set) var frameNumber = 0

    /// The random generator that stands for WinQuake's one `rand()`.
    ///
    /// The client draws from it once every host frame and for its effects. A host that runs a local server
    /// lends it to the server for the server's frame, so that both draw from one sequence as they do in
    /// WinQuake.
    public var random = QuakeRandomGenerator()

    /// The profile the local server chose for the level, or `nil` when no local server chose one.
    ///
    /// The host sets it when its server starts a level, so that the client decodes the map the same way and
    /// keeps the same limits as the server. `nil` is for a server over the network: its maps load classic
    /// unless only the extended rules read them, and the client keeps WinQuake's limits either way.
    ///
    /// ``reset()`` leaves it as it was. ``connect(to:)`` clears it for a demo or a remote server, so that the last
    /// local level's profile isn't used for them.
    public var levelProfile: EngineProfile?

    /// The clock for vkQuake's per-frame particle draws, made under the extended profile (ledger L16).
    ///
    /// It isn't cleared between levels, because vkQuake keeps its times in statics.
    var scriptedParticleClock = ScriptedParticleClock()

    /// The name, colours and spawn parameters the client signs on with.
    public var identity = PlayerIdentity()

    /// The reliable message being built for the server (`cls.message`).
    var outgoing = NetworkMessageWriter()

    /// The distance the console reaches down the screen, in lines of a 200-line screen.
    ///
    /// The console covers the whole screen, at 200, until the client is signed on. After that it slides
    /// to 100 while ``isConsoleOpen`` is `true` and to 0 otherwise, at 300 lines a second.
    public internal(set) var consoleHeight: Float = 200

    /// A Boolean value that indicates whether the player has the console down (`key_dest == key_console`).
    ///
    /// The host sets this each frame from where the keys go.
    public var isConsoleOpen = false

    /// Creates a client that has no level and isn't signed on.
    ///
    /// ```swift
    /// client = GameClient(assets: assets, source: .localServer)
    /// ```
    ///
    /// - Parameters:
    ///   - assets: The game files that levels, models, sounds and the palette are loaded from.
    ///   - source: The origin of the messages the client is going to receive.
    public init(assets: GameAssets, source: MessageSource) {
        self.assets = assets
        self.source = source
    }

    /// A Boolean value that indicates whether entities move smoothly between server messages.
    ///
    /// It is `true` for a demo played at its own speed and for a remote server, as in `CL_LerpPoint`. A
    /// timedemo and a local server show each message as it arrives.
    var interpolatesMotion: Bool { source == .demo || source == .remoteServer }

    /// A Boolean value that indicates whether the view turns as a recording turned (`cls.demoplayback`).
    var usesRecordedAngles: Bool { source == .demo || source == .timedemo }

    /// The level the server described, or `nil` before the first `svc_serverinfo`.
    public var world: ClientWorld? { state.world }

    /// The client's clock in seconds, which runs between the times of the last two server messages
    /// (`cl.time`).
    public var time: Double { state.time }

    /// The server's time in the newest message, in seconds (`cl.mtime[0]`).
    public var serverTime: Double { state.serverTime }

    /// The server's time in the message before the newest, in seconds (`cl.mtime[1]`).
    public var previousServerTime: Double { state.previousServerTime }

    /// A Boolean value that indicates whether the client is in the game: ``signOn`` has reached
    /// ``signedOn``.
    public var isSignedOn: Bool { signOn == Self.signedOn }

    /// The number of the entity the camera follows, which is the player's own (`cl.viewentity`).
    public var viewEntity: Int { state.viewEntity }

    /// The 64 light style patterns, each a string with one letter for every tenth of a second.
    ///
    /// A letter gives the style's brightness, from `a` for dark through `m` for normal to `z` for double.
    /// A style the server hasn't set is an empty string.
    public var lightStyles: [String] { state.lightStyles }

    /// The statistics the status bar shows, such as health and ammunition (`cl.stats`).
    public var stats: ClientStats { state.stats }

    /// The music track the level asked for, and the track to loop after it (`svc_cdtrack`).
    ///
    /// Both are 0 until the server names a track.
    public var musicTrack: (track: Int, loop: Int) { (state.cdTrack, state.loopTrack) }

    /// A Boolean value that indicates whether the level has ended and the screen shows the scoreboard, the
    /// finale text or a cutscene (`cl.intermission != 0`).
    public var isAtIntermission: Bool { state.intermission != nil }

    /// Starts a host frame: counts it, runs the console commands the server sent and advances the clock.
    ///
    /// This does the work of ``startFrame()``, then runs every line waiting in the client's command buffer
    /// (lines the client doesn't own are dropped), then moves the client's clock on by `delta` and
    /// forgets the sounds of the frame before. The demo player calls it; a host that runs a server calls
    /// ``startFrame()`` and ``advanceTime(by:)`` at their own stages of the frame.
    ///
    /// ```swift
    /// client.beginFrame(delta: delta)
    /// try readRecords(observer: observer)
    /// return try client.makeFrame(delta: delta)
    /// ```
    ///
    /// - Parameter delta: The length of the host frame, in seconds.
    public mutating func beginFrame(delta: Double) {
        startFrame()
        runCommands()
        state.oldTime = state.time
        state.time += delta
        state.sounds.removeAll(keepingCapacity: true)
    }

    /// Records the view angles that a demo record carries (`cl.mviewangles`).
    ///
    /// The client keeps the newest angles and the ones before them. When it plays a recording,
    /// ``makeFrame(delta:pitchDrift:)`` turns the view to a place between the two. Call this before
    /// ``receive(_:observer:)`` for the same record.
    ///
    /// - Parameter angles: The recorded pitch, yaw and roll, in degrees.
    public mutating func receiveRecordedAngles(_ angles: SIMD3<Float>) {
        state.previousRecordedAngles = state.latestRecordedAngles
        state.latestRecordedAngles = angles
    }

    /// Applies every message in `datagram`, in order.
    ///
    /// The messages are decoded by a ``ServerMessageParser`` and applied one at a time, so a failure
    /// leaves the messages before it applied. The client stops early when a message is
    /// `svc_disconnect`, and applies nothing when ``isDisconnected`` is already `true`. The player is
    /// taken to be off the ground until a message in the datagram says otherwise.
    ///
    /// ```swift
    /// try client.receive(message.bytes)
    /// if client.isDisconnected { return disconnect() }
    /// ```
    ///
    /// - Parameters:
    ///   - datagram: The bytes of one server datagram or one demo record, holding zero or more messages.
    ///   - observer: A closure called after each message is applied. Its arguments are the offset of the
    ///     message's first byte in `datagram`, the offset just past its last byte, and its command byte.
    ///     The default does nothing.
    /// - Throws: ``MessageFailure`` naming the first message that couldn't be decoded or applied.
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

    /// Returns the name to report for a message that starts with `commandByte`.
    ///
    /// - Parameter commandByte: The first byte of a message.
    /// - Returns: `entity update` when the byte's top bit marks a compact entity update; WinQuake's name
    ///   for the command, such as `svc_serverinfo`; or `command` and the byte's value when the byte isn't
    ///   a command.
    private static func name(ofCommandByte commandByte: UInt8) -> String {
        if commandByte & ServerCommand.entityUpdateMarker != 0 { return "entity update" }
        return ServerCommand(rawValue: commandByte)?.protocolName ?? "command \(commandByte)"
    }

    /// Counts a host frame and draws its random number.
    ///
    /// WinQuake's `_Host_Frame` calls `rand()` at the top of every frame "to keep the random time
    /// dependent". The client draws from ``random`` at the same point, so that the numbers the game draws
    /// afterwards match. ``beginFrame(delta:)`` calls this; a host that doesn't use that method calls this
    /// once at the start of each frame.
    public mutating func startFrame() {
        frameNumber += 1
        _ = random.next()
    }

    /// Runs every line waiting in the command buffer through ``runConsoleCommand(_:)``.
    ///
    /// Lines that name a command the client doesn't own are dropped, because those commands belong to the
    /// host.
    private mutating func runCommands() {
        while let line = commands.removeNextLine() {
            // Other console commands belong to the host, not the client.
            runConsoleCommand(CommandTokenizer.words(in: line))
        }
    }

    /// Runs a console command if it is one the client owns; returns whether it was.
    ///
    /// The client owns three commands, and matches their names without regard to case:
    ///
    /// - `bf` starts the bonus flash that tints the screen when the player picks something up.
    /// - `reconnect` takes the sign-on stage back to 0, ready for the server to sign the client on again.
    /// - `v_cshift` sets the tint the screen has in open air from its red, green, blue and percent words.
    ///
    /// ```swift
    /// client.runConsoleCommand(["v_cshift", "255", "0", "0", "64"])
    /// ```
    ///
    /// - Parameter words: The command's name followed by its arguments.
    /// - Returns: `true` if the client ran the command; otherwise, `false`, and the command is left for
    ///   the host.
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
