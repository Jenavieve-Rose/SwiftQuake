// SPDX-License-Identifier: GPL-2.0-or-later
import Synchronization

/// A network inside one process, with no operating-system sockets: every socket is on one host, and a packet
/// sent to a port is waiting there at once.
///
/// Tests use it to run servers and clients together without UDP.
///
/// A socket opened with port 0 gets the next free number from 50,000. A packet for a different host
/// than ``host``, or for a port nobody has open, is dropped.
///
/// ```swift
/// let network = SimulatedNetwork()
/// let server = try network.openSocket(port: 26000)
/// let client = try network.openSocket(port: 0)
/// client.send([1, 2, 3], to: NetworkAddress(host: network.host, port: 26000))
/// let packet = server.receive()
/// ```
public final class SimulatedNetwork: DatagramNetwork {
    /// The host every simulated socket is on.
    public let host: String

    /// The open sockets, keyed by port.
    private let sockets = Mutex<[UInt16: SimulatedSocket]>([:])

    /// The next port given to a socket opened on port 0.
    private let nextPort = Mutex<UInt16>(50_000)

    /// Creates a network with no sockets.
    ///
    /// - Parameter host: The address every socket reports and accepts packets for.
    public init(host: String = "127.0.0.1") {
        self.host = host
    }

    /// Opens a socket on `port`, or on the next free number from 50,000 when `port` is 0.
    ///
    /// - Parameter port: The port to open, or 0 to let the network choose.
    /// - Returns: The new socket.
    /// - Throws: ``NetworkFailure`` when `port` is already open.
    public func openSocket(port: UInt16) throws(NetworkFailure) -> any DatagramSocket {
        let chosen =
            port != 0
            ? port
            : nextPort.withLock { next in
                defer { next &+= 1 }
                return next
            }
        let socket = SimulatedSocket(network: self, port: chosen)
        let isFree = sockets.withLock { sockets in
            guard sockets[chosen] == nil else { return false }
            sockets[chosen] = socket
            return true
        }
        guard isFree else { throw NetworkFailure("Port \(chosen) is in use") }
        return socket
    }

    /// Puts a packet in the inbox of the socket at `address`, if there is one on this host.
    ///
    /// - Parameters:
    ///   - bytes: The packet's contents.
    ///   - port: The sending socket's port, which becomes the packet's source.
    ///   - address: Where to deliver it.
    fileprivate func deliver(_ bytes: [UInt8], from port: UInt16, to address: NetworkAddress) {
        guard address.host == host else { return }
        let target = sockets.withLock { $0[address.port] }
        target?.inbox.deliver(ReceivedPacket(bytes: bytes, source: NetworkAddress(host: host, port: port)))
    }

    /// Frees a port so that it can be opened again.
    ///
    /// - Parameter port: The port of a socket that closed.
    fileprivate func release(port: UInt16) {
        _ = sockets.withLock { $0.removeValue(forKey: port) }
    }
}

/// A socket on a ``SimulatedNetwork``.
///
/// ``SimulatedNetwork/openSocket(port:)`` makes one. Sending hands the packet to the network, which puts
/// it in the target socket's inbox; reading takes from this socket's own inbox.
private final class SimulatedSocket: DatagramSocket {
    /// The port this socket is open on.
    let localPort: UInt16

    /// The packets waiting to be read.
    let inbox = PacketInbox()

    /// The network the socket belongs to.
    private let network: SimulatedNetwork

    /// Whether ``close()`` has run.
    private let isClosed = Atomic<Bool>(false)

    /// Creates a socket.
    ///
    /// - Parameters:
    ///   - network: The network the socket belongs to.
    ///   - port: The port the socket is open on.
    init(network: SimulatedNetwork, port: UInt16) {
        self.network = network
        localPort = port
    }

    /// Sends a packet to `address`; does nothing once the socket is closed.
    ///
    /// - Parameters:
    ///   - bytes: The packet's contents.
    ///   - address: The destination.
    func send(_ bytes: [UInt8], to address: NetworkAddress) {
        guard !isClosed.load(ordering: .relaxed) else { return }
        network.deliver(bytes, from: localPort, to: address)
    }

    /// Takes the oldest waiting packet.
    ///
    /// - Returns: The packet, or `nil` if none is waiting or the socket is closed.
    func receive() -> ReceivedPacket? {
        isClosed.load(ordering: .relaxed) ? nil : inbox.take()
    }

    /// Closes the socket, frees its port and drops the packets waiting in its inbox.
    func close() {
        guard !isClosed.exchange(true, ordering: .relaxed) else { return }
        network.release(port: localPort)
        inbox.removeAll()
    }
}
