// SPDX-License-Identifier: GPL-2.0-or-later
// The 2.0 wire golden (design doc 2.0, section 5): the bytes the classic engine puts on the wire, pinned before
// any protocol code is generalised, so Phase 13's refactors can prove they changed nothing.
import CryptoKit
import Foundation
import QuakeAssets
import QuakeClient
import QuakeNetworking

/// One line of `QuakeHostTests/Fixtures/wire-golden.tsv`: a name, a message count, a byte count and a SHA-256.
///
/// The wire golden pins the bytes the classic engine puts on the wire before any protocol code is
/// generalised, so a later refactor can prove it changed nothing. ``line(name:datagrams:)`` pins the server
/// side, from the messages a local server delivered to its client. ``demoLine(assets:demo:)`` pins the
/// client side, from what the client's parser makes of a retail demo. Each returns the line as tab-separated
/// text, which the tests compare with the fixture.
///
/// ```swift
/// let line = WireGolden.line(name: "encounter/e1m1", datagrams: datagrams)
/// ```
public enum WireGolden {
    /// Returns the golden line for the messages a local server delivered to its client.
    ///
    /// Each message is hashed as its reliability (one byte, 1 for reliable), its length (little-endian 32-bit)
    /// and its bytes, in order.
    ///
    /// ```swift
    /// let line = WireGolden.line(name: "encounter/e1m1", datagrams: datagrams)
    /// ```
    ///
    /// - Parameters:
    ///   - name: The name to put at the start of the line.
    ///   - datagrams: The messages the server delivered, in order.
    /// - Returns: The line: the name, the message count, the byte count and the hex SHA-256, separated by tabs.
    public static func line(name: String, datagrams: [ChannelMessage]) -> String {
        var hasher = SHA256()
        var total = 0
        for message in datagrams {
            let count = message.bytes.count
            let length = (0..<4).map { UInt8(truncatingIfNeeded: count >> ($0 * 8)) }
            hasher.update(data: [message.isReliable ? 1 : 0] + length)
            hasher.update(data: message.bytes)
            total += message.bytes.count
        }
        return format(name: name, count: datagrams.count, bytes: total, digest: hasher.finalize())
    }

    /// Returns the golden line for a retail demo played as a timedemo.
    ///
    /// The digest covers every parsed message's span and command byte, and each frame's camera and
    /// entities, so a parser change that decodes anything differently shows. The demo runs on a fixed
    /// 1/60-second clock, so the result doesn't depend on the machine's speed.
    ///
    /// ```swift
    /// let line = try WireGolden.demoLine(assets: assets, demo: "demo1")
    /// ```
    ///
    /// - Parameters:
    ///   - assets: The game's files, which hold the demo.
    ///   - demo: The demo's name, such as `demo1`.
    /// - Returns: The line, named `demo/<demo>`, in the same form as ``line(name:datagrams:)``.
    /// - Throws: Any error raised by opening or playing the demo.
    public static func demoLine(assets: GameAssets, demo: String) throws -> String {
        var player = try DemoPlayer(assets: assets, demoNamed: demo, isTimedemo: true)
        let log = DigestLog()
        let observer = DemoPlayer.Observer(
            record: { record, frame in log.add("P \(frame) \(record.datagram.count)\n", bytes: record.datagram.count) },
            message: { start, end, command in log.add("M \(start) \(end) \(command)\n", messages: 1) })
        var clock = HostClock()
        while player.ending == nil {
            _ = clock.advance(by: 1 / 60, isTimedemo: true)
            guard let frame = try player.advance(delta: clock.frameDuration, observer: observer) else { continue }
            log.add("F \(frame.number) \(frame.camera) \(frame.entities)\n")
        }
        return format(name: "demo/\(demo)", count: log.messages, bytes: log.bytes, digest: log.hasher.finalize())
    }

    /// Returns one golden line from its parts.
    ///
    /// - Parameters:
    ///   - name: The line's name.
    ///   - count: The number of messages hashed.
    ///   - bytes: The number of bytes hashed.
    ///   - digest: The SHA-256 of what was hashed.
    /// - Returns: The four fields separated by tabs, with the digest in lowercase hex.
    private static func format(name: String, count: Int, bytes: Int, digest: SHA256.Digest) -> String {
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "\(name)\t\(count)\t\(bytes)\t\(hex)"
    }
}

/// Accumulates the demo digest from the player's observer callbacks.
///
/// ``WireGolden/demoLine(assets:demo:)`` makes one for each demo, adds a text line to it for each record, message
/// and frame, and reads the hash and the two counts at the end.
private final class DigestLog {
    /// The running hash of every line added.
    var hasher = SHA256()

    /// The number of parsed messages counted so far.
    var messages = 0

    /// The number of datagram bytes counted so far.
    var bytes = 0

    /// Hashes a line of text and adds to the counts.
    ///
    /// - Parameters:
    ///   - text: The line to hash.
    ///   - messages: The messages to add to the count.
    ///   - bytes: The bytes to add to the count.
    func add(_ text: String, messages: Int = 0, bytes: Int = 0) {
        hasher.update(data: Data(text.utf8))
        self.messages += messages
        self.bytes += bytes
    }
}
