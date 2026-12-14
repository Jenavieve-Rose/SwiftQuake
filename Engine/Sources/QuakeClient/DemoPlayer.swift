// SPDX-License-Identifier: GPL-2.0-or-later
// Demo pacing follows id Software's WinQuake cl_demo.c (CL_GetMessage) and cl_main.c (CL_ReadFromServer).
import Foundation
import QuakeAssets
import QuakeFoundation

/// Plays a recording through a `GameClient`, one host frame per `advance(delta:)`.
///
/// At normal pace a record is read whenever the client's clock passes the server time of the last one. In
/// `timedemo` one record is read per frame, as fast as frames come. Before sign-on completes, records are read
/// until it does.
///
/// The player owns the client it feeds and the recording it reads. Each call to ``advance(delta:observer:)``
/// reads as many records as the pacing calls for, then returns a snapshot of the client for the renderer.
/// When the recording ends, ``ending`` says why and later calls return `nil`.
///
/// ```swift
/// var player = try DemoPlayer(assets: assets, demoNamed: "demo1")
/// while let frame = try player.advance(delta: 1.0 / 72) {
///     renderer.draw(frame)
/// }
/// ```
public struct DemoPlayer: Sendable {
    /// Why playback stopped.
    ///
    /// ``DemoPlayer/ending`` holds one once playback has stopped, and stays `nil` until then.
    ///
    /// ```swift
    /// if player.ending == .endOfFile { startNextDemo() }
    /// ```
    public enum Ending: Sendable, Equatable {
        /// The file ran out.
        case endOfFile

        /// The recording's own `svc_disconnect`.
        case disconnected

        /// A record could not be read or applied; the error was thrown.
        case failed
    }

    /// Sees each record as it is read and each message as it is applied, for traces.
    ///
    /// ```swift
    /// let observer = DemoPlayer.Observer(
    ///     record: { record, frame in print("record \(record.number) at frame \(frame)") },
    ///     message: { start, end, command in print("message \(command) in \(start)..<\(end)") })
    /// ```
    public struct Observer {
        /// Called for each record just after it is read, before its messages are applied.
        ///
        /// The arguments are the record and the client's frame number at that moment.
        public var record: (_ record: DemoRecording.Record, _ frameNumber: Int) -> Void

        /// Called for each server message as the client applies it.
        ///
        /// The arguments are the message's first and last byte positions in the record's datagram and its
        /// command byte.
        public var message: (_ start: Int, _ end: Int, _ commandByte: UInt8) -> Void

        /// Creates an observer from its two callbacks.
        ///
        /// - Parameters:
        ///   - record: Called for each record as it is read, with the record and the client's frame number.
        ///   - message: Called for each message as it is applied, with its byte range and command byte.
        public init(
            record: @escaping (DemoRecording.Record, Int) -> Void,
            message: @escaping (Int, Int, UInt8) -> Void
        ) {
            self.record = record
            self.message = message
        }
    }

    /// The client the recording's messages are applied to.
    public private(set) var client: GameClient

    /// The recording being played, with its read position.
    public private(set) var recording: DemoRecording

    /// Why playback stopped, or `nil` while it is still going.
    public private(set) var ending: Ending?

    /// Creates a player for a recording that is already loaded.
    ///
    /// - Parameters:
    ///   - assets: The game files the client loads the level's models and sounds from.
    ///   - recording: The decoded recording to play.
    ///   - isTimedemo: Whether to read one record per frame, as the `timedemo` command does.
    public init(assets: GameAssets, recording: DemoRecording, isTimedemo: Bool = false) {
        client = GameClient(assets: assets, source: isTimedemo ? .timedemo : .demo)
        self.recording = recording
    }

    /// Creates a player for `<name>.dem` from the game files.
    ///
    /// - Parameters:
    ///   - assets: The game files to read the recording from, and the client loads the level from.
    ///   - name: The demo's name, with or without the `.dem` extension.
    ///   - isTimedemo: Whether to read one record per frame, as the `timedemo` command does.
    /// - Throws: An error when the file is missing or isn't a valid recording.
    public init(assets: GameAssets, demoNamed name: String, isTimedemo: Bool = false) throws {
        let path = name.hasSuffix(".dem") ? name : name + ".dem"
        let recording = try DemoRecording(data: assets.files.file(path).contents, name: path)
        self.init(assets: assets, recording: recording, isTimedemo: isTimedemo)
    }

    /// Lets the game act on the client between host frames: an in-game demo plays through the game's own
    /// client, so the console and the status bar's settings stay with it (`LocalGame.readDemo`).
    ///
    /// - Parameter change: Called once, immediately, with the client to change.
    /// - Returns: Whatever `change` returns.
    /// - Throws: Whatever `change` throws.
    public mutating func changeClient<Result>(_ change: (inout GameClient) throws -> Result) rethrows -> Result {
        try change(&client)
    }

    /// Runs one host frame of `delta` seconds and returns its snapshot, or `nil` once playback has ended.
    ///
    /// A failure ends playback and is thrown as a `MalformedDataError` naming the record and file offset.
    ///
    /// ```swift
    /// while let frame = try player.advance(delta: 1.0 / 72) { renderer.draw(frame) }
    /// ```
    ///
    /// - Parameters:
    ///   - delta: The frame's length in seconds; it must be finite, above 0 and at most 1.
    ///   - observer: Called for each record and message of the frame, or `nil` for no tracing.
    /// - Returns: The client's snapshot for the frame, or `nil` when playback has ended (see ``ending``).
    /// - Throws: `MalformedDataError` when `delta` is out of range or a record can't be read or applied.
    public mutating func advance(delta: Double, observer: Observer? = nil) throws -> RenderFrame? {
        guard ending == nil else { return nil }
        guard delta.isFinite, delta > 0, delta <= 1 else {
            ending = .failed
            throw MalformedDataError(
                file: recording.name, section: "playback", offset: 0, reason: "frame time \(delta)")
        }
        do {
            client.beginFrame(delta: delta)
            try readRecords(observer: observer)
            if ending != nil { return nil }
            return try client.makeFrame(delta: delta)
        } catch {
            ending = .failed
            throw error
        }
    }

    /// Reads and applies records until the frame's pacing is satisfied or the recording ends.
    ///
    /// Sets ``ending`` when the file runs out or the client disconnects.
    ///
    /// - Parameter observer: Called for each record and message, or `nil`.
    /// - Throws: `MalformedDataError` naming the record, the command and the file offset of a bad message.
    private mutating func readRecords(observer: Observer?) throws {
        var hasReadSignedOnRecord = false
        while needsAnotherRecord(hasReadSignedOnRecord: hasReadSignedOnRecord) {
            if client.isSignedOn { hasReadSignedOnRecord = true }
            guard let record = try recording.nextRecord() else {
                ending = .endOfFile
                return
            }
            observer?.record(record, client.frameNumber)
            client.receiveRecordedAngles(record.viewAngles)
            do {
                try client.receive(record.datagram, observer: observer?.message ?? { _, _, _ in })
            } catch {
                throw MalformedDataError(
                    file: recording.name, section: "record \(record.number), \(error.commandName)",
                    offset: record.fileOffset(ofDatagramByte: error.offset), reason: error.reason)
            }
            if client.isDisconnected {
                ending = .disconnected
                return
            }
        }
    }

    /// Returns `true` if `CL_GetMessage` would read another record this frame; otherwise, `false`.
    ///
    /// - Parameter hasReadSignedOnRecord: Whether a record has already been read this frame while the
    ///   client was signed on; a `timedemo` reads only one such record per frame.
    /// - Returns: Whether the loop should read another record.
    private func needsAnotherRecord(hasReadSignedOnRecord: Bool) -> Bool {
        guard client.isSignedOn else { return true }
        if client.source == .timedemo { return !hasReadSignedOnRecord }
        return client.time > client.serverTime
    }
}
