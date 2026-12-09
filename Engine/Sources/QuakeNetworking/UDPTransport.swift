// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake net_udp.c (UDP_Init, UDP_OpenSocket, UDP_Read, UDP_Write,
// UDP_CloseSocket) on Network.framework.
import Dispatch
import Foundation
import Network
import Synchronization

/// UDP over Network.framework, IPv4 only, as NetQuake's `net_udp.c`.
public struct UDPTransport: DatagramNetwork {
    /// How long opening a socket may wait for the system to bind it.
    public static let openTimeout: DispatchTimeInterval = .seconds(2)

    public init() {}

    public func openSocket(port: UInt16) throws(NetworkFailure) -> any DatagramSocket {
        try UDPSocket(port: port)
    }
}

/// One local UDP port that sends to and reads from any peer.
///
/// Network.framework has no unconnected UDP socket, so this is built from its parts: an `NWListener`
/// on the port receives from new peers, and each peer gets an `NWConnection` that shares the port
/// (`allowLocalEndpointReuse`), so packets to it leave from this port as `sendto` would send them.
/// Packets arrive on the socket's queue and wait in an inbox until the game reads them.
public final class UDPSocket: DatagramSocket {
    public let localPort: UInt16
    private let listener: NWListener
    private let peers: PeerTable

    init(port: UInt16) throws(NetworkFailure) {
        let queue = DispatchQueue(label: "SwiftQuake.UDPSocket")
        let parameters = NWParameters.udp
        parameters.allowLocalEndpointReuse = true
        do {
            listener = try NWListener(using: parameters, on: NWEndpoint.Port(rawValue: port) ?? .any)
        } catch {
            throw NetworkFailure("UDP_OpenSocket: \(error)")
        }
        let peers = PeerTable(queue: queue)
        self.peers = peers
        // A listener must have its connection handler before it starts.
        listener.newConnectionHandler = { connection in peers.adopt(connection) }
        localPort = try Self.start(listener, on: queue)
        peers.localPort = localPort
    }

    deinit {
        close()
    }

    /// Starts the listener and waits until it is bound; returns its port.
    private static func start(_ listener: NWListener, on queue: DispatchQueue) throws(NetworkFailure) -> UInt16 {
        let outcome = Mutex<Result<UInt16, NetworkFailure>?>(nil)
        let settled = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in
            let result: Result<UInt16, NetworkFailure>? =
                switch state {
                case .ready: .success(listener.port?.rawValue ?? 0)
                case .failed(let error): .failure(NetworkFailure("UDP_OpenSocket: \(error)"))
                case .cancelled: .failure(NetworkFailure("UDP_OpenSocket: cancelled"))
                default: nil
                }
            guard let result else { return }
            let isFirst = outcome.withLock { outcome in
                defer { if outcome == nil { outcome = result } }
                return outcome == nil
            }
            if isFirst { settled.signal() }
        }
        listener.start(queue: queue)
        let isSettled = settled.wait(timeout: .now() + UDPTransport.openTimeout) == .success
        let result = outcome.withLock { $0 }
        if isSettled, case .success(let port) = result { return port }
        listener.cancel()
        if case .failure(let error) = result { throw error }
        throw NetworkFailure("UDP_OpenSocket: timed out")
    }

    public func send(_ bytes: [UInt8], to address: NetworkAddress) {
        peers.send(bytes, to: address)
    }

    public func receive() -> ReceivedPacket? {
        peers.inbox.take()
    }

    public func close() {
        listener.newConnectionHandler = nil
        listener.stateUpdateHandler = nil
        listener.cancel()
        peers.closeAll()
    }
}

/// A socket's connection to each peer, and the packets they delivered.
private final class PeerTable: Sendable {
    /// How long closing waits for packets already sent to leave, as `sendto` has sent them by the
    /// time it returns: a goodbye sent just before closing still goes out.
    static let flushTimeout: DispatchTimeInterval = .milliseconds(250)
    let inbox = PacketInbox()
    private let queue: DispatchQueue
    /// Sends the system has not yet handed to the network.
    private let pending = DispatchGroup()
    /// The connection to each peer; `nil` once the socket is closed.
    private let connections = Mutex<[NetworkAddress: NWConnection]?>([:])
    private let port = Atomic<UInt16>(0)

    init(queue: DispatchQueue) {
        self.queue = queue
    }

    var localPort: UInt16 {
        get { port.load(ordering: .acquiring) }
        set { port.store(newValue, ordering: .releasing) }
    }

    /// The connection to `address`, opened from this socket's port if there is none yet.
    func connection(to address: NetworkAddress) -> NWConnection? {
        let found: (connection: NWConnection, isNew: Bool)? = connections.withLock { connections in
            guard connections != nil else { return nil }
            if let existing = connections?[address] { return (existing, false) }
            let created = makeConnection(to: address)
            connections?[address] = created
            return (created, true)
        }
        guard let (connection, isNew) = found else { return nil }
        if isNew { start(connection, peer: address) }
        return connection
    }

    /// `sendto`: queues the packet on the connection to `address`. Like `sendto` on a datagram
    /// socket, a failed send is not reported.
    func send(_ bytes: [UInt8], to address: NetworkAddress) {
        guard let connection = connection(to: address) else { return }
        pending.enter()
        connection.send(content: Data(bytes), completion: .contentProcessed { [pending] _ in pending.leave() })
    }

    /// A peer the listener heard from first.
    func adopt(_ connection: NWConnection) {
        guard case .hostPort(let host, let port) = connection.endpoint else { return connection.cancel() }
        let address = NetworkAddress(host: Self.text(of: host), port: port.rawValue)
        let isOpen = connections.withLock { connections in
            guard connections != nil else { return false }
            connections?[address]?.cancel()
            connections?[address] = connection
            return true
        }
        guard isOpen else { return connection.cancel() }
        start(connection, peer: address)
    }

    func closeAll() {
        let open = connections.withLock { connections in
            defer { connections = nil }
            return connections.map { Array($0.values) } ?? []
        }
        _ = pending.wait(timeout: .now() + Self.flushTimeout)
        for connection in open { connection.cancel() }
        inbox.removeAll()
    }

    private func makeConnection(to address: NetworkAddress) -> NWConnection {
        let parameters = NWParameters.udp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(
            host: .ipv4(.any), port: NWEndpoint.Port(rawValue: localPort) ?? .any)
        let endpoint = NWEndpoint.hostPort(
            host: NWEndpoint.Host(address.host), port: NWEndpoint.Port(rawValue: address.port) ?? .any)
        return NWConnection(to: endpoint, using: parameters)
    }

    private func start(_ connection: NWConnection, peer: NetworkAddress) {
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard case .failed = state, let connection else { return }
            // A peer that went away; a later send to it opens a fresh connection.
            _ = self?.connections.withLock { connections in
                if connections?[peer] === connection { connections?[peer] = nil }
            }
        }
        connection.start(queue: queue)
        receiveNext(on: connection, from: peer)
    }

    private func receiveNext(on connection: NWConnection, from peer: NetworkAddress) {
        connection.receiveMessage { [weak self, weak connection] content, _, _, error in
            guard let self, let connection else { return }
            if let content { inbox.deliver(ReceivedPacket(bytes: Array(content), source: peer)) }
            if error == nil, connection.state != .cancelled { receiveNext(on: connection, from: peer) }
        }
    }

    /// Dotted decimal for an IPv4 host, without any interface suffix. An IPv4 address mapped into
    /// IPv6 is shown as IPv4.
    static func text(of host: NWEndpoint.Host) -> String {
        switch host {
        case .ipv4(let address): String(describing: address).split(separator: "%").first.map(String.init) ?? ""
        case .ipv6(let address):
            address.asIPv4.map { text(of: .ipv4($0)) } ?? String(describing: address)
        case .name(let name, _): name
        @unknown default: String(describing: host)
        }
    }
}
