// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake net_udp.c (UDP_StringToAddr, UDP_AddrToString, UDP_GetAddrFromName,
// UDP_AddrCompare).
import Darwin

/// An IPv4 address and UDP port, as NetQuake's `sockaddr_in`.
///
/// NetQuake peers speak IPv4 only, so the host is always a dotted decimal address. Make one directly
/// from a known host and port, or with ``init(resolving:defaultPort:)`` from text the player typed,
/// such as the argument of the `connect` command.
///
/// ```swift
/// let server = NetworkAddress(resolving: "localhost:26001")
/// // NetworkAddress(host: "127.0.0.1", port: 26001)
/// ```
public struct NetworkAddress: Sendable, Hashable, CustomStringConvertible {
    /// The host as a dotted decimal address, such as `192.168.1.4`.
    public var host: String

    /// The UDP port.
    public var port: UInt16

    /// The port a server listens on unless told otherwise: 26000 (`DEFAULTnet_hostport`).
    public static let defaultPort: UInt16 = 26000

    /// Creates an address from a host and port.
    ///
    /// - Parameters:
    ///   - host: A dotted decimal IPv4 address. It isn't checked.
    ///   - port: The UDP port.
    public init(host: String, port: UInt16) {
        self.host = host
        self.port = port
    }

    /// `UDP_AddrToString`: `host:port`.
    public var description: String { "\(host):\(port)" }

    /// Creates an address from a dotted address or a host name, with an optional `:port`, resolved to IPv4
    /// (`UDP_GetAddrFromName`).
    ///
    /// The port is whatever follows the last colon. The initializer fails when the name doesn't resolve,
    /// or the port isn't a number from 1 to 65535.
    ///
    /// ```swift
    /// NetworkAddress(resolving: "127.0.0.1")  // host 127.0.0.1, port 26000
    /// NetworkAddress(resolving: "127.0.0.1:0")  // nil
    /// ```
    ///
    /// - Parameters:
    ///   - text: A dotted address or host name, optionally followed by `:` and a port.
    ///   - defaultPort: The port to use when `text` has none.
    public init?(resolving text: String, defaultPort: UInt16 = Self.defaultPort) {
        var name = Substring(text)
        var port = defaultPort
        if let colon = text.lastIndex(of: ":") {
            guard let parsed = UInt16(text[text.index(after: colon)...]), parsed != 0 else { return nil }
            port = parsed
            name = text[..<colon]
        }
        guard !name.isEmpty, let host = Self.resolve(String(name)) else { return nil }
        self.init(host: host, port: port)
    }

    /// Returns the first IPv4 address of an interface that is up and not the loopback, as other machines on
    /// the network reach this one.
    ///
    /// This is the address `UDP_Init` stores in `my_tcpip_address`.
    ///
    /// - Returns: The address as dotted decimal, or `nil` if no interface qualifies.
    public static func localHost() -> String? {
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0, let first = interfaces else { return nil }
        defer { freeifaddrs(interfaces) }
        for interface in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(interface.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0, let address = interface.pointee.ifa_addr,
                address.pointee.sa_family == UInt8(AF_INET)
            else { continue }
            var internet = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            if let text = text(of: &internet) { return text }
        }
        return nil
    }

    /// Returns an IPv4 address as text, through `inet_ntop`.
    ///
    /// - Parameter address: The address, in network byte order.
    /// - Returns: The address as dotted decimal, or `nil` if the conversion fails.
    private static func text(of address: inout in_addr) -> String? {
        var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        guard inet_ntop(AF_INET, &address, &text, socklen_t(text.count)) != nil else { return nil }
        return String(decoding: text.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// Resolves a name to an IPv4 address through `getaddrinfo`, as `gethostbyname` does.
    ///
    /// - Parameter name: A host name or dotted address.
    /// - Returns: The first IPv4 address as dotted decimal, or `nil` if the name doesn't resolve.
    private static func resolve(_ name: String) -> String? {
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_DGRAM
        var results: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(name, nil, &hints, &results) == 0, let first = results else { return nil }
        defer { freeaddrinfo(results) }
        guard let address = first.pointee.ai_addr, first.pointee.ai_family == AF_INET else { return nil }
        // The address is in network byte order; inet_ntop reads it as such.
        var internet = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
        return text(of: &internet)
    }
}
