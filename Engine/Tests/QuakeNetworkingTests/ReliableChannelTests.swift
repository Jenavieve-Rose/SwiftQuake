// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeFoundation
import QuakeNetworking
import Testing

/// Two channels joined by a link that can lose, duplicate and reorder packets, driven by a seeded
/// generator so every run sees the same faults.
private struct LossyLink {
    var lossPercent: UInt32 = 0
    var duplicationPercent: UInt32 = 0
    var reorderPercent: UInt32 = 0
    private var random = QuakeRandomGenerator()
    private var inFlight: [[Datagram]] = [[], []]
    var ends = [ReliableChannel(), ReliableChannel()]
    var delivered: [[ChannelMessage]] = [[], []]
    var time = 0.0

    init(firstSequence: UInt32 = 0, loss: UInt32 = 0, duplication: UInt32 = 0, reorder: UInt32 = 0) {
        ends = [ReliableChannel(firstSequence: firstSequence), ReliableChannel(firstSequence: firstSequence)]
        lossPercent = loss
        duplicationPercent = duplication
        reorderPercent = reorder
    }

    private mutating func percent() -> UInt32 { UInt32(random.next()) % 100 }

    /// Moves each end's outgoing packets onto the wire toward the other end, with faults.
    private mutating func transmit() {
        for end in 0..<2 {
            for packet in ends[end].takeOutgoing() {
                if percent() < lossPercent { continue }
                var queue = inFlight[1 - end]
                if percent() < reorderPercent && !queue.isEmpty {
                    queue.insert(packet, at: queue.count - 1)
                } else {
                    queue.append(packet)
                }
                if percent() < duplicationPercent { queue.append(packet) }
                inFlight[1 - end] = queue
            }
        }
    }

    /// One tenth of a second: every end reads what reached it, as a host frame does.
    mutating func step() {
        time += 0.1
        transmit()
        for end in 0..<2 {
            ends[end].retransmitIfDue(at: time)
            for packet in inFlight[end] {
                if let message = ends[end].receive(packet) { delivered[end].append(message) }
            }
            inFlight[end].removeAll()
            ends[end].sendDueFragment(at: time)
        }
    }

    /// Sends `messages` reliably from end 0, each as soon as the last is acknowledged.
    mutating func sendReliably(_ messages: [[UInt8]], unreliableEachStep: Bool = false) throws {
        var pending = messages[...]
        var steps = 0
        var counter: UInt8 = 0
        while !pending.isEmpty || !ends[0].canSendReliable(at: time) {
            if let next = pending.first, ends[0].canSendReliable(at: time) {
                try ends[0].sendReliable(next, at: time)
                pending.removeFirst()
            }
            if unreliableEachStep {
                counter &+= 1
                try ends[0].sendUnreliable([counter])
            }
            step()
            steps += 1
            guard steps < 100_000 else { throw ChannelError.busy }
        }
        for _ in 0..<3 { step() }
    }
}

@Suite("Reliable channel")
struct ReliableChannelTests {
    /// Messages of every size class: one byte, exactly one packet, one byte over, and the largest.
    static let messages: [[UInt8]] = [1, 1024, 1025, 3000, 8192, 7, 2049].enumerated().map { index, count in
        (0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ index) }
    }

    @Test("A clean link fragments and reassembles each message in order")
    func cleanLink() throws {
        var link = LossyLink()
        try link.sendReliably(Self.messages)
        #expect(link.delivered[1] == Self.messages.map { ChannelMessage(isReliable: true, bytes: $0) })
    }

    @Test("Fragments follow Datagram_SendMessage: 1,024 bytes each, the last marked", arguments: [1024, 1025, 3000])
    func fragmentation(length: Int) throws {
        var channel = ReliableChannel()
        try channel.sendReliable([UInt8](repeating: 9, count: length), at: 0)
        var fragments: [Datagram] = channel.takeOutgoing()
        while case .reliable(let sequence, let isEnd, _) = fragments.last, !isEnd {
            _ = channel.receive(.acknowledgement(sequence: sequence))
            channel.sendDueFragment(at: 0)
            fragments += channel.takeOutgoing()
        }
        let sizes = fragments.map { if case .reliable(_, _, let payload) = $0 { payload.count } else { -1 } }
        #expect(sizes.reduce(0, +) == length && sizes.dropLast().allSatisfy { $0 == 1024 })
        #expect(fragments.count == (length + 1023) / 1024)
    }

    @Test(
        "Loss, duplication and reordering recover in order (T9.2)",
        arguments: [(30, 0, 0), (0, 40, 0), (0, 0, 50), (25, 25, 25)])
    func lossyLink(faults: (UInt32, UInt32, UInt32)) throws {
        var link = LossyLink(loss: faults.0, duplication: faults.1, reorder: faults.2)
        try link.sendReliably(Self.messages, unreliableEachStep: true)
        let reliable = link.delivered[1].filter(\.isReliable)
        #expect(reliable == Self.messages.map { ChannelMessage(isReliable: true, bytes: $0) })
        // Unreliable updates may be lost but never arrive twice or out of order.
        let counters = link.delivered[1].filter { !$0.isReliable }.map { Int($0.bytes[0]) }
        #expect(zip(counters, counters.dropFirst()).allSatisfy { $0 < $1 || $0 - $1 > 200 })
        #expect(!counters.isEmpty)
    }

    @Test("A fragment is sent again after a second without its acknowledgement")
    func retransmission() throws {
        var channel = ReliableChannel()
        try channel.sendReliable([1, 2, 3], at: 10)
        let first = channel.takeOutgoing()
        channel.retransmitIfDue(at: 11)
        #expect(channel.takeOutgoing().isEmpty)
        channel.retransmitIfDue(at: 11.01)
        #expect(channel.takeOutgoing() == first)
        #expect(throws: ChannelError.busy) {
            var copy = channel
            try copy.sendReliable([4], at: 11.02)
        }
        _ = channel.receive(.acknowledgement(sequence: 0))
        let isReady5925 = channel.canSendReliable(at: 11.03)
        #expect(isReady5925)
    }

    @Test("Stale and duplicate acknowledgements are ignored")
    func staleAcknowledgements() throws {
        var channel = ReliableChannel()
        try channel.sendReliable([UInt8](repeating: 1, count: 2000), at: 0)
        _ = channel.receive(.acknowledgement(sequence: 7))
        let isReady6263 = channel.canSendReliable(at: 0)
        #expect(!isReady6263)
        _ = channel.receive(.acknowledgement(sequence: 0))
        _ = channel.receive(.acknowledgement(sequence: 0))
        let isReady6430 = channel.canSendReliable(at: 0)
        #expect(!isReady6430)  // Sends the second fragment, sequence 1.
        _ = channel.receive(.acknowledgement(sequence: 1))
        let isReady6581 = channel.canSendReliable(at: 0)
        #expect(isReady6581)
    }

    @Test("Sequences wrap past 2³² - 1 on every path (T9.3)", arguments: [UInt32.max - 3, UInt32.max])
    func wraparound(firstSequence: UInt32) throws {
        var link = LossyLink(firstSequence: firstSequence, loss: 20, duplication: 20, reorder: 20)
        try link.sendReliably(Self.messages, unreliableEachStep: true)
        #expect(
            link.delivered[1].filter(\.isReliable) == Self.messages.map { ChannelMessage(isReliable: true, bytes: $0) })
        #expect(link.delivered[1].contains { !$0.isReliable })
        // An unreliable update numbered just past the wrap is newer than one just before it.
        var receiver = ReliableChannel(firstSequence: .max)
        let afterWrap = receiver.receive(.unreliable(sequence: 1, payload: [1]))
        let beforeWrap = receiver.receive(.unreliable(sequence: .max, payload: [2]))
        let later = receiver.receive(.unreliable(sequence: 2, payload: [3]))
        #expect(afterWrap != nil && beforeWrap == nil && later != nil)
    }

    @Test("Messages of the wrong size are refused")
    func sizes() {
        let channel = ReliableChannel()
        #expect(throws: ChannelError.badLength) {
            var copy = channel
            try copy.sendReliable([], at: 0)
        }
        #expect(throws: ChannelError.badLength) {
            var copy = channel
            try copy.sendReliable([UInt8](repeating: 0, count: 8193), at: 0)
        }
        #expect(throws: ChannelError.badLength) {
            var copy = channel
            try copy.sendUnreliable([UInt8](repeating: 0, count: 1025))
        }
    }
}
