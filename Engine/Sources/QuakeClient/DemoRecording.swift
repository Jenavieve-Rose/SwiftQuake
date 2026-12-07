// SPDX-License-Identifier: GPL-2.0-or-later
// The `.dem` layout follows id Software's WinQuake cl_demo.c (CL_PlayDemo_f, CL_GetMessage).
import Foundation
import QuakeFoundation

/// A recorded game: a CD track line, then records of a length, three view angles and one server datagram.
public struct DemoRecording: Sendable {
    /// One recorded server datagram and the view angles the player had when it arrived.
    public struct Record: Sendable, Equatable {
        /// Counts from 1.
        public let number: Int
        /// Where the record's header starts in the file.
        public let fileOffset: Int
        public let viewAngles: SIMD3<Float>
        public let datagram: [UInt8]

        /// The file offset of a byte within the datagram.
        public func fileOffset(ofDatagramByte offset: Int) -> Int {
            fileOffset + DemoRecording.recordHeaderSize + offset
        }
    }

    /// The largest datagram a record may hold (`MAX_MSGLEN`).
    public static let maximumDatagramLength = 8000
    static let recordHeaderSize = 16
    static let maximumTrackLineLength = 16

    public let name: String
    /// The CD track the recording asks for, or -1 to use the level's own.
    public let cdTrack: Int
    private var reader: BinaryReader
    public private(set) var recordsRead = 0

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

    /// The next record, or `nil` at the end of the file. A zero-length record also ends playback, because
    /// WinQuake's read of zero bytes reports failure.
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
