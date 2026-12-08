// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeFoundation
import QuakeNetworking
import Testing

@Suite("Loopback channel")
struct LoopbackChannelTests {
    @Test("A pending connection is accepted once")
    func acceptOnce() {
        var channel = LoopbackChannel.connect()
        #expect(channel.isConnectionPending)
        let first = channel.acceptConnection()
        let second = channel.acceptConnection()
        var idle = LoopbackChannel()
        let idleAccepts = idle.acceptConnection()
        #expect(first && !second && !idleAccepts)
    }

    @Test("Messages arrive in order at the far end only")
    func ordering() throws {
        var channel = LoopbackChannel.connect()
        try channel.sendReliable([1, 2], from: .server)
        channel.sendUnreliable([3], from: .server)
        #expect(!channel.hasMessages(at: .server))
        var received: [ChannelMessage] = []
        while let message = channel.receive(at: .client) { received.append(message) }
        #expect(
            received == [
                ChannelMessage(isReliable: true, bytes: [1, 2]), ChannelMessage(isReliable: false, bytes: [3]),
            ])
    }

    @Test("A reliable sender waits until the far end reads")
    func reliableWindow() throws {
        var channel = LoopbackChannel.connect()
        #expect(channel.canSendReliable(from: .client))
        try channel.sendReliable([7], from: .client)
        #expect(!channel.canSendReliable(from: .client))
        #expect(channel.canSendReliable(from: .server))
        channel.sendUnreliable([8], from: .client)
        _ = channel.receive(at: .server)
        #expect(channel.canSendReliable(from: .client))
    }

    @Test("A full queue rejects reliable messages and drops datagrams")
    func overflow() {
        var channel = LoopbackChannel.connect()
        // Each message takes its length plus four, rounded up to four: this one fills the queue.
        channel.sendUnreliable([UInt8](repeating: 0, count: QuakeProtocol.maximumMessage - 4), from: .server)
        let acceptedWhenFull = channel.sendUnreliable([1], from: .server)
        var overflowed = false
        do {
            try channel.sendReliable([1], from: .server)
        } catch {
            overflowed = true
        }
        _ = channel.receive(at: .client)
        let acceptedAfterRead = channel.sendUnreliable([1], from: .server)
        #expect(!acceptedWhenFull && overflowed && acceptedAfterRead)
    }
}
