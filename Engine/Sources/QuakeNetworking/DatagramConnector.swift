// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake net_dgrm.c (_Datagram_Connect), without blocking the game: each
// call to `poll` does what one pass of its wait loop would.

/// A client's request to join a server, in progress.
///
/// The request goes to the server's control port up to three times, two and a half seconds apart.
/// An accepting reply names the port the server opened for this client; the connection then sends
/// there from the same local socket.
public struct DatagramConnector: Sendable {
    /// `_Datagram_Connect`'s three tries, each waiting this long, in seconds.
    public static let attempts = 3
    public static let attemptTimeout = 2.5

    public let server: NetworkAddress
    private let socket: any DatagramSocket
    private var attempt = 0
    private var attemptStart: Double
    private var isFinished = false

    /// Opens a socket on a free port and sends the first request. The console prints "trying...".
    public init(server: NetworkAddress, network: any DatagramNetwork, at time: Double) throws(NetworkFailure) {
        self.server = server
        socket = try network.openSocket(port: 0)
        attemptStart = time
        sendRequest()
    }

    /// One pass of the wait: a reply ends it, and a silent attempt is followed by the next one.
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
    public mutating func cancel() {
        guard !isFinished else { return }
        isFinished = true
        socket.close()
    }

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

    private mutating func fail(_ reason: String) -> ConnectProgress {
        cancel()
        return .failed(reason: reason)
    }

    private func sendRequest() {
        let request = ControlMessage.connectRequest(
            game: ControlMessage.gameName, version: ControlMessage.protocolVersion)
        socket.send(Datagram.control(request).encoded, to: server)
    }
}

/// Where a connection request stands.
public enum ConnectProgress: Sendable {
    /// Still waiting; `output` is console text to show, such as "still trying...".
    case waiting(output: String)
    /// "Connection accepted".
    case connected(DatagramConnection)
    /// The reason the server gave, or "No Response" or "Bad Response".
    case failed(reason: String)
}
