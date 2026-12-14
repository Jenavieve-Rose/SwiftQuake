// SPDX-License-Identifier: GPL-2.0-or-later
// Chunk 8.2 and audit A8.1: the ring between the mixer and the sound device.
import Foundation
import QuakeClient
import Testing

@Suite("Audio ring")
struct AudioRingTests {
    @Test("Frames come out in order as floats, are silenced once played, and advance the device position")
    func rendersInOrder() {
        let ring = AudioRing()
        ring.write([16384, -16384, 8192, -8192, 0, 32767][...], startingAt: 0)
        var left = [Float](repeating: 9, count: 4)
        var right = [Float](repeating: 9, count: 4)
        let rendered = left.withUnsafeMutableBufferPointer { left in
            right.withUnsafeMutableBufferPointer { right in ring.render(frameCount: 4, left: left, right: right) }
        }
        #expect(rendered)
        #expect(left == [0.5, 0.25, 0, 0])
        #expect(right == [-0.5, -0.25, Float(32767) / 32768, 0])
        #expect(ring.playedFrames == 4)

        // What was played is silence the next time round the ring.
        var again = [Float](repeating: 9, count: 3)
        var againRight = again
        ring.write([][...], startingAt: AudioRing.frameCapacity)
        _ = again.withUnsafeMutableBufferPointer { left in
            againRight.withUnsafeMutableBufferPointer { right in ring.render(frameCount: 3, left: left, right: right) }
        }
        #expect(again == [0, 0, 0])
    }

    @Test("Writes and playback wrap round the end of the ring")
    func wraps() {
        let ring = AudioRing()
        let last = AudioRing.frameCapacity - 1
        // The device plays up to the ring's last frame, then the mixer paints across the end, as it paints at most
        // half the ring ahead of the device.
        Self.render(ring, frames: last)
        ring.write([100, 200, 300, 400][...], startingAt: last)
        let (left, right) = Self.render(ring, frames: 2)
        #expect(left == [Float(100) / 32768, Float(300) / 32768])
        #expect(right == [Float(200) / 32768, Float(400) / 32768])
        #expect(ring.playedFrames == last + 2)
    }

    @discardableResult
    private static func render(_ ring: AudioRing, frames: Int) -> (left: [Float], right: [Float]) {
        var left = [Float](repeating: 0, count: frames)
        var right = left
        _ = left.withUnsafeMutableBufferPointer { left in
            right.withUnsafeMutableBufferPointer { right in ring.render(frameCount: frames, left: left, right: right) }
        }
        return (left, right)
    }

    /// A8.1: the device's render path waits for nothing, allocates nothing and does no I/O. Read from the source,
    /// as A7.3 reads the frame path.
    @Test("The render path never waits for the lock, allocates or does I/O (A8.1)")
    func renderPathIsRealTimeSafe() throws {
        let source = try String(
            contentsOf: URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().appending(path: "Sources/QuakeClient/AudioRing.swift"), encoding: .utf8)
        let start = try #require(source.range(of: "public func render("))
        let rest = start.upperBound..<source.endIndex
        let end = try #require(source.range(of: "public struct AudioRingSink", range: rest))
        let body = source[start.lowerBound..<end.lowerBound].split(separator: "\n")
            .filter { !$0.drop { $0 == " " }.hasPrefix("//") }.joined(separator: "\n")
        #expect(body.contains("withLockIfAvailable"))
        for forbidden in [
            "withLock {", "withLock(", "append", "Array(", "[Float](", "[Int16](", "print(", "FileHandle", "Data(",
            "String(", "DispatchQueue", "await",
        ] {
            #expect(!body.contains(forbidden), "render uses \(forbidden)")
        }
    }
}
