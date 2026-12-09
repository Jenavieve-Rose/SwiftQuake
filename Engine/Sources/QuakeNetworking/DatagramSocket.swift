// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake net_udp.c (UDP_OpenSocket, UDP_Read, UDP_Write, UDP_CloseSocket):
// one local port that sends to and reads from any peer, without blocking.
import Synchronization

/// A packet read from a socket and the address it came from.
public struct ReceivedPacket: Sendable, Equatable {
    public var bytes: [UInt8]
    public var source: NetworkAddress

    public init(bytes: [UInt8], source: NetworkAddress) {
        self.bytes = bytes
        self.source = source
    }
}

/// A UDP socket as NetQuake's LAN drivers use one. Reading never waits; it returns `nil` when no
/// packet is waiting. A closed socket drops what is sent to it and reads nothing.
public protocol DatagramSocket: AnyObject, Sendable {
    /// The local port, chosen by the system when the socket was opened on port 0.
    var localPort: UInt16 { get }
    /// `UDP_Write`.
    func send(_ bytes: [UInt8], to address: NetworkAddress)
    /// `UDP_Read`: the oldest waiting packet.
    func receive() -> ReceivedPacket?
    /// `UDP_CloseSocket`.
    func close()
}

/// Opens sockets: UDP for play over a network, or an in-process network for tests.
public protocol DatagramNetwork: Sendable {
    /// `UDP_OpenSocket`: a socket on `port`, or on a free port when `port` is 0.
    func openSocket(port: UInt16) throws(NetworkFailure) -> any DatagramSocket
}

/// A socket could not be opened.
public struct NetworkFailure: Error, Sendable, Equatable, CustomStringConvertible {
    public var description: String

    public init(_ description: String) {
        self.description = description
    }
}

/// Packets waiting to be read, shared between the thread that delivers them and the game.
/// Holds at most `capacity` packets; later arrivals are dropped, as a full socket buffer drops them.
final class PacketInbox: Sendable {
    static let capacity = 512
    private let packets = Mutex<[ReceivedPacket]>([])

    func deliver(_ packet: ReceivedPacket) {
        packets.withLock { packets in
            if packets.count < Self.capacity { packets.append(packet) }
        }
    }

    func take() -> ReceivedPacket? {
        packets.withLock { packets in packets.isEmpty ? nil : packets.removeFirst() }
    }

    func removeAll() {
        packets.withLock { $0.removeAll() }
    }
}
