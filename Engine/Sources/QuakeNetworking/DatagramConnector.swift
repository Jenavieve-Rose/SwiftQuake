// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake net_dgrm.c (_Datagram_Connect), without blocking the game: each
// call to `poll` does what one pass of its wait loop would.

/// A client's request to join a server, in progress.
///
/// The request goes to the server's control port up to three times, two and a half seconds apart.
/// An accepting reply names the port the server opened for this client; the connection then sends
/// there from the same local socket.
///
/// The owner calls ``poll(at:)`` every frame until it returns something other than `waiting`; nothing
/// blocks. It follows `_Datagram_Connect`, whose wait loop ``poll(at:)`` runs one pass of.
///
/// ```swift
/// var connector = try DatagramConnector(server: address, network: transport, at: realTime)
/// switch connector.poll(at: realTime) {
/// case .waiting(let output): console.print(output)
/// case .connected(let connection): start(connection)
/// case .failed(let reason): console.print(reason)
/// }
/// ```
public struct DatagramConnector: Sendable {
    /// The number of tries before the request gives up, as `_Datagram_Connect` makes.
    public static let attempts = 3

    /// How long each try waits for a reply, in seconds.
    public static let attemptTimeout = 2.5

    /// The server's control address: its host and listening port.
    public let server: NetworkAddress

    /// The local socket the requests go out from.
    ///
    /// A successful connection keeps using it.
    private let socket: any DatagramSocket

    /// The number of requests sent so far, less one.
    private var attempt = 0

    /// When the current try began, in the owner's clock.
    private var attemptStart: Double

    /// A Boolean value that indicates whether the request has ended, by success, failure or ``cancel()``.
    private var isFinished = false

    /// Creates a request and sends the first try.
    ///
    /// Opens a socket on a free port and sends the first connect request. The console prints "trying...".
    ///
    /// ```swift
    /// var connector = try DatagramConnector(server: address, network: transport, at: realTime)
    /// ```
    ///
    /// - Parameters:
    ///   - server: The server's host and control port.
    ///   - network: The network to open the local socket on.
    ///   - time: The current time, in seconds on the owner's clock.
    /// - Throws: `NetworkFailure` when no socket can be opened.
    public init(server: NetworkAddress, network: any DatagramNetwork, at time: Double) throws(NetworkFailure) {
        self.server = server
        socket = try network.openSocket(port: 0)
        attemptStart = time
        sendRequest()
    }

    /// Returns where the request stands after one pass of the wait.
    ///
    /// A control reply from the server ends the request; a try that gets no reply within
    /// ``attemptTimeout`` is followed by the next, up to ``attempts``. Once the request has ended, every
    /// call returns `failed`.
    ///
    /// - Parameter time: The current time, in seconds on the owner's clock.
    /// - Returns: `waiting` while the request is open, `connected` with the new connection when the
    ///   server accepted, or `failed` with the reason.
    public mutating func poll(at time: Double) -> ConnectProgress {
        guard !isFinished else { return .failed(reason: "Connection closed") }
        while let packet = socket.receive() {
            // Only a whole control packet from the server's control port is an answer.
            guard packet.source == server, case .control(let reply)? = try? Datagram(decoding: packet.bytes) else {
                continue
            }
            return finish(with: reply, at: time)
        }
        guard time - attemptStart >= Self.attemptTimeout else { return .waiting(output: "") }
        attempt += 1
        guard attempt < Self.attempts else { return fail("No Response") }
        attemptStart = time
        sendRequest()
        return .waiting(output: "still trying...\n")
    }

    /// Stops waiting and closes the socket.
    ///
    /// Does nothing if the request has already ended.
    public mutating func cancel() {
        guard !isFinished else { return }
        isFinished = true
        socket.close()
    }

    /// Acts on the server's reply: connects on `accept`, and fails on a refusal or anything else.
    ///
    /// - Parameters:
    ///   - reply: The control message the server sent.
    ///   - time: The current time, in seconds on the owner's clock.
    /// - Returns: `connected` for a valid `accept`; otherwise `failed`, with the server's reason if it
    ///   rejected the request.
    private mutating func finish(with reply: ControlMessage, at time: Double) -> ConnectProgress {
        switch reply {
        case .reject(let reason):
            cancel()
            return .failed(reason: String(reason.prefix(31)))
        case .accept(let port):
            guard let port = UInt16(exactly: port), port != 0 else { return fail("Bad Response") }
            isFinished = true
            let peer = NetworkAddress(host: server.host, port: port)
            return .connected(DatagramConnection(socket: socket, peer: peer, at: time))
        default:
            return fail("Bad Response")
        }
    }

    /// Ends the request, closes the socket and returns `failed` with `reason`.
    ///
    /// - Parameter reason: The text to report.
    /// - Returns: `failed(reason:)`.
    private mutating func fail(_ reason: String) -> ConnectProgress {
        cancel()
        return .failed(reason: reason)
    }

    /// Sends one connect request to the server's control port.
    private func sendRequest() {
        let request = ControlMessage.connectRequest(
            game: ControlMessage.gameName, version: ControlMessage.protocolVersion)
        socket.send(Datagram.control(request).encoded, to: server)
    }
}

/// Where a connection request stands.
///
/// ``DatagramConnector/poll(at:)`` returns one each time it is called.
public enum ConnectProgress: Sendable {
    /// Still waiting; `output` is console text to show, such as "still trying...".
    case waiting(output: String)
    /// The server accepted, and this is the connection to it ("Connection accepted").
    case connected(DatagramConnection)
    /// The reason the server gave, or "No Response" or "Bad Response".
    case failed(reason: String)
}
