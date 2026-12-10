// SPDX-License-Identifier: GPL-2.0-or-later
// The 2.0 wire golden (design doc 2.0, section 5): the bytes the classic engine puts on the wire, pinned before
// any protocol code is generalised, so Phase 13's refactors can prove they changed nothing.
import CryptoKit
import Foundation
import QuakeAssets
import QuakeClient
import QuakeNetworking

/// One line of `QuakeHostTests/Fixtures/wire-golden.tsv`: a name, a message count, a byte count and a SHA-256.
public enum WireGolden {
    /// The server side: every message a local server delivered to its client, in order. Each is hashed as its
    /// reliability, its length (little-endian 32-bit) and its bytes.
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

    /// The client side: a retail demo played as a timedemo. Every parsed message's span and command byte, and
    /// each frame's camera and entities, so a parser change that decodes anything differently shows.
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

    private static func format(name: String, count: Int, bytes: Int, digest: SHA256.Digest) -> String {
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "\(name)\t\(count)\t\(bytes)\t\(hex)"
    }
}

/// Accumulates the demo digest from the player's observer callbacks.
private final class DigestLog {
    var hasher = SHA256()
    var messages = 0
    var bytes = 0

    func add(_ text: String, messages: Int = 0, bytes: Int = 0) {
        hasher.update(data: Data(text.utf8))
        self.messages += messages
        self.bytes += bytes
    }
}
