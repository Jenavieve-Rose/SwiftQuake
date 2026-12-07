// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeClient
import QuakeFoundation
import Testing

@Suite("Demo recordings")
struct DemoRecordingTests {
    @Test("Records carry their number, file offset, view angles and datagram")
    func records() throws {
        var demo = DemoBuilder(trackLine: "2\r\n")
        demo.record([1, 2], angles: SIMD3(90, 10, 0))
        demo.record([1])
        var recording = try DemoRecording(data: demo.data, name: "reader.dem")
        #expect(recording.cdTrack == 2)
        let first = try #require(try recording.nextRecord())
        #expect(first.number == 1 && first.fileOffset == 3 && first.viewAngles == SIMD3(90, 10, 0))
        #expect(first.datagram == [1, 2] && first.fileOffset(ofDatagramByte: 1) == 20)
        #expect(try recording.nextRecord()?.fileOffset == 21)
        #expect(try recording.nextRecord() == nil)
        #expect(recording.recordsRead == 2)
    }

    @Test("A zero-length record ends playback, as WinQuake's zero-byte read does")
    func zeroLengthEnds() throws {
        var demo = DemoBuilder()
        demo.record([])
        demo.record([1])
        var recording = try DemoRecording(data: demo.data, name: "empty.dem")
        #expect(try recording.nextRecord() == nil)
    }

    @Test(
        "A broken record fails with the file, record and byte offset",
        arguments: [
            (Data([4, 0]), 3, "record 1"),
            (record(length: -1), 3, "record 1"),
            (record(length: 8001), 3, "record 1"),
            (record(length: 4, payload: [1]), 3, "record 1"),
            (record(length: 1, payload: [1], yaw: .nan), 11, "record 1"),
        ] as [(Data, Int, String)])
    func brokenRecord(tail: Data, offset: Int, section: String) throws {
        var recording = try DemoRecording(data: Data("-1\n".utf8) + tail, name: "broken.dem")
        let error = #expect(throws: MalformedDataError.self) { try recording.nextRecord() }
        #expect(
            error?.file == "broken.dem" && error?.section == section && error?.offset == offset,
            "\(String(describing: error))")
    }

    @Test("The CD track line must be a number ended by a newline", arguments: ["no track\n", "12345678901234567890"])
    func badTrackLine(text: String) {
        #expect(throws: MalformedDataError.self) { try DemoRecording(data: Data(text.utf8), name: "track.dem") }
    }

    private static func record(length: Int32, payload: [UInt8] = [], yaw: Float = 0) -> Data {
        var demo = DemoBuilder(trackLine: "")
        demo.record(payload, length: length, angles: SIMD3(0, yaw, 0))
        return demo.data
    }
}
