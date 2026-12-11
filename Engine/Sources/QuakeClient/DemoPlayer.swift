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
public struct DemoPlayer: Sendable {
    public enum Ending: Sendable, Equatable {
        /// The file ran out.
        case endOfFile
        /// The recording's own `svc_disconnect`.
        case disconnected
        /// A record could not be read or applied; the error was thrown.
        case failed
    }

    /// Sees each record as it is read and each message as it is applied, for traces.
    public struct Observer {
        public var record: (_ record: DemoRecording.Record, _ frameNumber: Int) -> Void
        public var message: (_ start: Int, _ end: Int, _ commandByte: UInt8) -> Void

        public init(
            record: @escaping (DemoRecording.Record, Int) -> Void,
            message: @escaping (Int, Int, UInt8) -> Void
        ) {
            self.record = record
            self.message = message
        }
    }

    public private(set) var client: GameClient
    public private(set) var recording: DemoRecording
    public private(set) var ending: Ending?

    public init(assets: GameAssets, recording: DemoRecording, isTimedemo: Bool = false) {
        client = GameClient(assets: assets, source: isTimedemo ? .timedemo : .demo)
        self.recording = recording
    }

    /// Opens `<name>.dem` from the game files.
    public init(assets: GameAssets, demoNamed name: String, isTimedemo: Bool = false) throws {
        let path = name.hasSuffix(".dem") ? name : name + ".dem"
        let recording = try DemoRecording(data: assets.files.file(path).contents, name: path)
        self.init(assets: assets, recording: recording, isTimedemo: isTimedemo)
    }

    /// Lets the game act on the client between host frames: an in-game demo plays through the game's own
    /// client, so the console and the status bar's settings stay with it (`LocalGame.readDemo`).
    public mutating func changeClient<Result>(_ change: (inout GameClient) throws -> Result) rethrows -> Result {
        try change(&client)
    }

    /// Runs one host frame of `delta` seconds and returns its snapshot, or `nil` once playback has ended.
    /// A failure ends playback and is thrown as a `MalformedDataError` naming the record and file offset.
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

    /// Whether `CL_GetMessage` would read another record this frame.
    private func needsAnotherRecord(hasReadSignedOnRecord: Bool) -> Bool {
        guard client.isSignedOn else { return true }
        if client.source == .timedemo { return !hasReadSignedOnRecord }
        return client.time > client.serverTime
    }
}
