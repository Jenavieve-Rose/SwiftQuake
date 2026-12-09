// SPDX-License-Identifier: GPL-2.0-or-later
import Synchronization

/// A network inside one process, with no operating-system sockets: every socket is on one host,
/// and a packet sent to a port is waiting there at once. Tests use it to run servers and clients
/// together without UDP.
public final class SimulatedNetwork: DatagramNetwork {
    /// The host every simulated socket is on.
    public let host: String
    private let sockets = Mutex<[UInt16: SimulatedSocket]>([:])
    private let nextPort = Mutex<UInt16>(50_000)

    public init(host: String = "127.0.0.1") {
        self.host = host
    }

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

    fileprivate func deliver(_ bytes: [UInt8], from port: UInt16, to address: NetworkAddress) {
        guard address.host == host else { return }
        let target = sockets.withLock { $0[address.port] }
        target?.inbox.deliver(ReceivedPacket(bytes: bytes, source: NetworkAddress(host: host, port: port)))
    }

    fileprivate func release(port: UInt16) {
        _ = sockets.withLock { $0.removeValue(forKey: port) }
    }
}

private final class SimulatedSocket: DatagramSocket {
    let localPort: UInt16
    let inbox = PacketInbox()
    private let network: SimulatedNetwork
    private let isClosed = Atomic<Bool>(false)

    init(network: SimulatedNetwork, port: UInt16) {
        self.network = network
        localPort = port
    }

    func send(_ bytes: [UInt8], to address: NetworkAddress) {
        guard !isClosed.load(ordering: .relaxed) else { return }
        network.deliver(bytes, from: localPort, to: address)
    }

    func receive() -> ReceivedPacket? {
        isClosed.load(ordering: .relaxed) ? nil : inbox.take()
    }

    func close() {
        guard !isClosed.exchange(true, ordering: .relaxed) else { return }
        network.release(port: localPort)
        inbox.removeAll()
    }
}
