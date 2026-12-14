// SPDX-License-Identifier: GPL-2.0-or-later
// The `.dem` layout follows id Software's WinQuake cl_demo.c (CL_PlayDemo_f, CL_GetMessage).
import Foundation
import QuakeFoundation

/// A recorded game: a CD track line, then records of a length, three view angles and one server datagram.
///
/// A `.dem` file starts with a text line holding the CD track to play, ending in a line feed. After it come
/// records one after another. Each has a 16-byte header (the datagram's length as a 32-bit integer, then the
/// three view angles as 32-bit floats) followed by the datagram, which is the bytes the server sent the
/// client in one message. The reader follows WinQuake's `CL_PlayDemo_f` and `CL_GetMessage`
/// (`cl_demo.c`). Creating a recording reads only the track line; ``nextRecord()`` then reads the records
/// one at a time, so a damaged record is reported when playback reaches it and not before.
///
/// ```swift
/// var recording = try DemoRecording(data: file.contents, name: "demo1.dem")
/// while let record = try recording.nextRecord() {
///     play(record.datagram, viewAngles: record.viewAngles)
/// }
/// ```
public struct DemoRecording: Sendable {
    /// One recorded server datagram and the view angles the player had when it arrived.
    ///
    /// ``DemoRecording/nextRecord()`` makes these. The file offsets let a player report where in the file a
    /// malformed datagram sits.
    public struct Record: Sendable, Equatable {
        /// The record's position in the file, counting from 1.
        public let number: Int

        /// Where the record's header starts in the file, in bytes.
        public let fileOffset: Int

        /// The player's view angles when the record was made: pitch, yaw and roll, in degrees.
        public let viewAngles: SIMD3<Float>

        /// The server message bytes, as the client would have received them from the network.
        public let datagram: [UInt8]

        /// Returns the position in the file of a byte of the datagram.
        ///
        /// ```swift
        /// let position = record.fileOffset(ofDatagramByte: 1)
        /// ```
        ///
        /// - Parameter offset: The byte's index within ``datagram``, counting from 0.
        /// - Returns: The byte's offset from the start of the file, which is the record's header size past
        ///   ``fileOffset``, plus `offset`.
        public func fileOffset(ofDatagramByte offset: Int) -> Int {
            fileOffset + DemoRecording.recordHeaderSize + offset
        }
    }

    /// The largest datagram a record may hold (`MAX_MSGLEN`).
    public static let maximumDatagramLength = 8000

    /// The size of a record's header in bytes: a 32-bit length, then three 32-bit view angles.
    static let recordHeaderSize = 16

    /// The most bytes the CD track line may have before the line feed that ends it.
    static let maximumTrackLineLength = 16

    /// The file name the recording came from, used in error messages.
    public let name: String

    /// The CD track the recording asks for, or -1 to use the level's own.
    public let cdTrack: Int

    /// The reader positioned at the next record's header.
    private var reader: BinaryReader

    /// How many records ``nextRecord()`` has returned so far.
    public private(set) var recordsRead = 0

    /// Creates a recording from the bytes of a `.dem` file, reading its CD track line.
    ///
    /// The line is a whole number from -1 to 99, optionally followed by a carriage return, then a line feed.
    ///
    /// ```swift
    /// let recording = try DemoRecording(data: file.contents, name: path)
    /// ```
    ///
    /// - Parameters:
    ///   - data: The whole file.
    ///   - name: The file's name, which error messages quote.
    /// - Throws: `MalformedDataError` when the line is longer than 16 bytes, has no line feed, or isn't a
    ///   track number in -1...99.
    public init(data: Data, name: String) throws {
        self.name = name
        var reader = BinaryReader(data, file: name, section: "CD track line")
        var line: [UInt8] = []
        while true {
            try reader.require(line.count <= Self.maximumTrackLineLength, "the CD track line has no end")
            let byte = try reader.readByte()
            if byte == UInt8(ascii: "\n") { break }
            line.append(byte)
        }
        let text = String(decoding: line, as: UTF8.self).trimmingCharacters(in: .init(charactersIn: "\r"))
        guard let track = Int(text), (-1...99).contains(track) else {
            throw MalformedDataError(
                file: name, section: "CD track line", offset: 0, reason: "not a track number: \(text)")
        }
        cdTrack = track
        self.reader = reader
    }

    /// Returns the next record, or `nil` at the end of the file.
    ///
    /// A zero-length record also ends playback, because WinQuake's read of zero bytes reports failure.
    ///
    /// ```swift
    /// guard let record = try recording.nextRecord() else { return }  // The demo is over.
    /// ```
    ///
    /// - Returns: The record, with ``Record/number`` one more than the last, or `nil` when no bytes remain or
    ///   the record's datagram is empty.
    /// - Throws: `MalformedDataError` when the header is cut short, the datagram length is outside
    ///   0...``maximumDatagramLength``, or the datagram runs past the end of the file.
    public mutating func nextRecord() throws -> Record? {
        guard !reader.isAtEnd else { return nil }
        let headerOffset = reader.fileOffset
        let section = "record \(recordsRead + 1)"
        var header = try reader.subreader(
            at: reader.position, length: min(Self.recordHeaderSize, reader.remainingCount), section: section)
        guard header.count == Self.recordHeaderSize else {
            throw MalformedDataError(
                file: name, section: section, offset: headerOffset, reason: "the record header is cut short")
        }
        let length = try header.readInt(as: Int32.self)
        let angles = SIMD3(try header.readFloat(), try header.readFloat(), try header.readFloat())
        guard (0...Self.maximumDatagramLength).contains(length) else {
            throw MalformedDataError(
                file: name, section: section, offset: headerOffset, reason: "datagram length \(length)")
        }
        guard length <= reader.remainingCount - Self.recordHeaderSize else {
            throw MalformedDataError(
                file: name, section: section, offset: headerOffset, reason: "the datagram is cut short")
        }
        try reader.skip(Self.recordHeaderSize)
        let datagram = try reader.readByteArray(length)
        guard length > 0 else { return nil }
        recordsRead += 1
        return Record(number: recordsRead, fileOffset: headerOffset, viewAngles: angles, datagram: datagram)
    }
}
