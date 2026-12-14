// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake net_udp.c (UDP_Init, UDP_OpenSocket, UDP_Read, UDP_Write,
// UDP_CloseSocket) on Network.framework.
import Dispatch
import Foundation
import Network
import Synchronization

/// A network that opens real UDP sockets, using Network.framework.
///
/// This is the transport for play over a LAN or the internet. It speaks IPv4 only, as NetQuake's
/// `net_udp.c` does. It has no state of its own: each call to ``openSocket(port:)`` makes an independent
/// ``UDPSocket``. Tests use ``SimulatedNetwork`` instead when they don't want to touch the machine's
/// network.
///
/// ```swift
/// let socket = try UDPTransport().openSocket(port: 26000)
/// socket.send([0x80, 0x00], to: NetworkAddress(host: "127.0.0.1", port: 26001))
/// let packet = socket.receive()  // `nil` until a packet has arrived
/// ```
public struct UDPTransport: DatagramNetwork {
    /// How long opening a socket may wait for the system to bind it.
    ///
    /// ``UDPSocket`` fails to open with a `NetworkFailure` if the listener isn't ready after this long.
    public static let openTimeout: DispatchTimeInterval = .seconds(2)

    /// Creates a transport that opens UDP sockets.
    public init() {}

    /// Opens a UDP socket on a local port, as WinQuake's `UDP_OpenSocket` (`net_udp.c`) does.
    ///
    /// The call waits until the system has bound the port, for at most ``openTimeout``.
    ///
    /// ```swift
    /// let socket = try UDPTransport().openSocket(port: 0)
    /// print(socket.localPort)  // the port the system chose
    /// ```
    ///
    /// - Parameter port: The local port to bind, or 0 to let the system choose a free one.
    /// - Returns: A socket bound to the port. Its ``UDPSocket/localPort`` is the port actually bound.
    /// - Throws: `NetworkFailure` when the listener can't be created, fails or is cancelled while
    ///   starting, or isn't ready within ``openTimeout``.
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
///
/// Sending and reading never wait for the network. A socket is made by ``UDPTransport/openSocket(port:)``,
/// and the game closes it with ``close()``; letting go of the last reference closes it too.
///
/// ```swift
/// let socket = try UDPTransport().openSocket(port: 26000)
/// defer { socket.close() }
/// while let packet = socket.receive() {
///     print(packet.source, packet.bytes.count)
/// }
/// ```
public final class UDPSocket: DatagramSocket {
    /// The local port, which is the one asked for, or the one the system chose when 0 was asked for.
    public let localPort: UInt16

    /// The listener that receives packets from peers this socket hasn't sent to yet.
    private let listener: NWListener

    /// The connection to each peer, and the inbox the connections deliver into.
    private let peers: PeerTable

    /// Creates a socket bound to `port`, and waits until the system has bound it.
    ///
    /// - Parameter port: The local port to bind, or 0 to let the system choose a free one.
    /// - Throws: `NetworkFailure` when the listener can't be created, fails or is cancelled while
    ///   starting, or isn't ready within ``UDPTransport/openTimeout``.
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

    /// Starts the listener and waits until it is bound.
    ///
    /// The first state that settles the outcome wins: ready, failed or cancelled. If the listener isn't
    /// ready, it is cancelled before the error is thrown.
    ///
    /// - Parameters:
    ///   - listener: The listener to start. Its connection handler must already be set.
    ///   - queue: The queue the listener's events are delivered on.
    /// - Returns: The port the listener is bound to.
    /// - Throws: `NetworkFailure` when the listener fails or is cancelled, or isn't ready within
    ///   ``UDPTransport/openTimeout``.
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

    /// Sends a packet to a peer, as `UDP_Write`.
    ///
    /// The packet leaves from this socket's port. Like `sendto` on a datagram socket, a failed send isn't
    /// reported, and nothing is sent after the socket is closed.
    ///
    /// - Parameters:
    ///   - bytes: The packet's contents.
    ///   - address: The peer to send to.
    public func send(_ bytes: [UInt8], to address: NetworkAddress) {
        peers.send(bytes, to: address)
    }

    /// Returns the oldest packet that has arrived and hasn't been read, as `UDP_Read`.
    ///
    /// The call never waits. The inbox holds at most ``PacketInbox/capacity`` packets, and later
    /// arrivals are dropped.
    ///
    /// - Returns: The packet and the peer it came from, or `nil` when none is waiting.
    public func receive() -> ReceivedPacket? {
        peers.inbox.take()
    }

    /// Closes the socket, as `UDP_CloseSocket`.
    ///
    /// Packets already sent get up to 250 milliseconds to leave, so a goodbye sent just before closing
    /// still goes out. Unread packets are discarded. Closing a second time does nothing more.
    public func close() {
        listener.newConnectionHandler = nil
        listener.stateUpdateHandler = nil
        listener.cancel()
        peers.closeAll()
    }
}

/// A socket's connection to each peer, and the packets they delivered.
///
/// A connection is made the first time the socket sends to a peer, or when the listener hears from a
/// new one. Every connection receives on the socket's queue and delivers into ``inbox``. After
/// ``closeAll()`` the table makes no more connections and ignores new ones.
private final class PeerTable: Sendable {
    /// How long closing waits for packets already sent to leave, as `sendto` has sent them by the
    /// time it returns: a goodbye sent just before closing still goes out.
    static let flushTimeout: DispatchTimeInterval = .milliseconds(250)
    /// The packets received from every peer, waiting for the game to read them.
    let inbox = PacketInbox()

    /// The queue the connections run and deliver on.
    private let queue: DispatchQueue

    /// Sends the system has not yet handed to the network.
    private let pending = DispatchGroup()
    /// The connection to each peer; `nil` once the socket is closed.
    private let connections = Mutex<[NetworkAddress: NWConnection]?>([:])

    /// The socket's local port, which ``localPort`` reads and writes.
    private let port = Atomic<UInt16>(0)

    /// Creates a table with no connections.
    ///
    /// - Parameter queue: The queue the connections run and deliver on.
    init(queue: DispatchQueue) {
        self.queue = queue
    }

    /// The socket's local port, which new connections are bound to.
    ///
    /// The socket sets it once the listener is bound. It can be read from any thread.
    var localPort: UInt16 {
        get { port.load(ordering: .acquiring) }
        set { port.store(newValue, ordering: .releasing) }
    }

    /// Returns the connection to `address`, opening it from this socket's port if there is none yet.
    ///
    /// - Parameter address: The peer.
    /// - Returns: The connection, or `nil` once the table is closed.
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

    /// Queues a packet on the connection to `address`, as `sendto` does.
    ///
    /// Like `sendto` on a datagram socket, a failed send isn't reported.
    ///
    /// - Parameters:
    ///   - bytes: The packet's contents.
    ///   - address: The peer to send to.
    func send(_ bytes: [UInt8], to address: NetworkAddress) {
        guard let connection = connection(to: address) else { return }
        pending.enter()
        connection.send(content: Data(bytes), completion: .contentProcessed { [pending] _ in pending.leave() })
    }

    /// Takes over a connection the listener made for a peer that sent to this socket first.
    ///
    /// A connection already held for the same address is cancelled and replaced. A connection from a
    /// source that isn't a host and port, or that arrives after closing, is cancelled.
    ///
    /// - Parameter connection: The new connection.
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

    /// Closes every connection and discards the unread packets.
    ///
    /// Waits up to ``flushTimeout`` for packets already sent to leave before it cancels the
    /// connections. Afterwards ``connection(to:)`` returns `nil`.
    func closeAll() {
        let open = connections.withLock { connections in
            defer { connections = nil }
            return connections.map { Array($0.values) } ?? []
        }
        _ = pending.wait(timeout: .now() + Self.flushTimeout)
        for connection in open { connection.cancel() }
        inbox.removeAll()
    }

    /// Makes a connection to `address` that sends from this socket's local port.
    ///
    /// - Parameter address: The peer.
    /// - Returns: The connection, not yet started.
    private func makeConnection(to address: NetworkAddress) -> NWConnection {
        let parameters = NWParameters.udp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(
            host: .ipv4(.any), port: NWEndpoint.Port(rawValue: localPort) ?? .any)
        let endpoint = NWEndpoint.hostPort(
            host: NWEndpoint.Host(address.host), port: NWEndpoint.Port(rawValue: address.port) ?? .any)
        return NWConnection(to: endpoint, using: parameters)
    }

    /// Starts a connection and begins reading from it.
    ///
    /// When the connection fails, it is dropped from the table, so the next send to the peer opens a new
    /// one.
    ///
    /// - Parameters:
    ///   - connection: The connection to start.
    ///   - peer: The address the connection's packets are reported as coming from.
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

    /// Waits for the next packet on a connection, delivers it to the inbox and waits again.
    ///
    /// Reading stops when the connection reports an error or is cancelled.
    ///
    /// - Parameters:
    ///   - connection: The connection to read from.
    ///   - peer: The address reported as the source of each packet.
    private func receiveNext(on connection: NWConnection, from peer: NetworkAddress) {
        connection.receiveMessage { [weak self, weak connection] content, _, _, error in
            guard let self, let connection else { return }
            if let content { inbox.deliver(ReceivedPacket(bytes: Array(content), source: peer)) }
            if error == nil, connection.state != .cancelled { receiveNext(on: connection, from: peer) }
        }
    }

    /// Returns an endpoint's host as text: dotted decimal for IPv4, without any interface suffix.
    ///
    /// An IPv4 address mapped into IPv6 is shown as IPv4. A host name is returned as it is.
    ///
    /// - Parameter host: The host of an endpoint.
    /// - Returns: The host as the `host` of a ``NetworkAddress``.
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
