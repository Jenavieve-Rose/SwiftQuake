// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake net_udp.c (UDP_OpenSocket, UDP_Read, UDP_Write, UDP_CloseSocket):
// one local port that sends to and reads from any peer, without blocking.
import Synchronization

/// A packet read from a socket and the address it came from.
///
/// ``DatagramSocket/receive()`` returns these. The caller checks ``source`` before trusting ``bytes``,
/// since a socket accepts packets from any address.
///
/// ```swift
/// while let packet = socket.receive() {
///     guard packet.source == peer else { continue }
///     handle(packet.bytes)
/// }
/// ```
public struct ReceivedPacket: Sendable, Equatable {
    /// The packet's contents, a whole datagram.
    public var bytes: [UInt8]

    /// The address the packet was sent from.
    public var source: NetworkAddress

    /// Creates a received packet.
    ///
    /// - Parameters:
    ///   - bytes: The packet's contents.
    ///   - source: The address it was sent from.
    public init(bytes: [UInt8], source: NetworkAddress) {
        self.bytes = bytes
        self.source = source
    }
}

/// A UDP socket as NetQuake's LAN drivers use one.
///
/// Reading never waits; it returns `nil` when no packet is waiting. A closed socket drops what is sent to it
/// and reads nothing.
///
/// ``DatagramConnection``, ``DatagramConnector`` and ``DatagramListener`` use sockets only through
/// this protocol, so the same code runs over real UDP and over an in-process network in tests.
/// ``DatagramNetwork/openSocket(port:)`` makes them.
public protocol DatagramSocket: AnyObject, Sendable {
    /// The local port, chosen by the system when the socket was opened on port 0.
    var localPort: UInt16 { get }
    /// Sends one packet to `address` without waiting (`UDP_Write`).
    ///
    /// - Parameters:
    ///   - bytes: The packet's contents.
    ///   - address: The host and port to send to.
    func send(_ bytes: [UInt8], to address: NetworkAddress)
    /// Returns the oldest waiting packet, or `nil` if there is none (`UDP_Read`).
    ///
    /// - Returns: The packet and its source, removed from the socket.
    func receive() -> ReceivedPacket?
    /// Closes the socket (`UDP_CloseSocket`).
    func close()
}

/// Opens sockets: UDP for play over a network, or an in-process network for tests.
///
/// ``DatagramListener`` and ``DatagramConnector`` take one to open their sockets.
///
/// ```swift
/// let socket = try network.openSocket(port: 0)
/// print(socket.localPort)
/// ```
public protocol DatagramNetwork: Sendable {
    /// Opens a socket on `port`, or on a free port when `port` is 0 (`UDP_OpenSocket`).
    ///
    /// - Parameter port: The local port to bind, or 0 to let the system choose.
    /// - Returns: The open socket.
    /// - Throws: `NetworkFailure` when the socket can't be opened, such as when `port` is in use.
    func openSocket(port: UInt16) throws(NetworkFailure) -> any DatagramSocket
}

/// A socket could not be opened.
///
/// ``DatagramNetwork/openSocket(port:)`` throws it; its text says why, for the console.
///
/// ```swift
/// do {
///     socket = try network.openSocket(port: 26000)
/// } catch {
///     print("Unable to open socket: \(error)")
/// }
/// ```
public struct NetworkFailure: Error, Sendable, Equatable, CustomStringConvertible {
    /// Why the socket couldn't be opened, as text for the console.
    public var description: String

    /// Creates a failure with a reason.
    ///
    /// - Parameter description: Why the socket couldn't be opened.
    public init(_ description: String) {
        self.description = description
    }
}

/// Packets waiting to be read, shared between the thread that delivers them and the game.
///
/// Holds at most `capacity` packets; later arrivals are dropped, as a full socket buffer drops them.
///
/// A socket implementation owns one. Its receive thread calls ``deliver(_:)`` and the game calls
/// ``take()``; a lock guards the queue, which is first in, first out.
///
/// ```swift
/// inbox.deliver(ReceivedPacket(bytes: bytes, source: address))
/// let next = inbox.take()
/// ```
final class PacketInbox: Sendable {
    /// The most packets the inbox holds.
    static let capacity = 512

    /// The waiting packets, oldest first.
    private let packets = Mutex<[ReceivedPacket]>([])

    /// Adds a packet to the end of the queue, or drops it if the inbox is full.
    ///
    /// - Parameter packet: The packet that arrived.
    func deliver(_ packet: ReceivedPacket) {
        packets.withLock { packets in
            if packets.count < Self.capacity { packets.append(packet) }
        }
    }

    /// Removes and returns the oldest packet; returns `nil` if the inbox is empty.
    ///
    /// - Returns: The oldest waiting packet, if any.
    func take() -> ReceivedPacket? {
        packets.withLock { packets in packets.isEmpty ? nil : packets.removeFirst() }
    }

    /// Drops every waiting packet.
    func removeAll() {
        packets.withLock { $0.removeAll() }
    }
}
