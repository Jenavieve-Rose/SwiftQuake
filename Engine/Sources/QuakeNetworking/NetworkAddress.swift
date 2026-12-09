// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake net_udp.c (UDP_StringToAddr, UDP_AddrToString, UDP_GetAddrFromName,
// UDP_AddrCompare).
import Darwin

/// An IPv4 address and UDP port, as NetQuake's `sockaddr_in`. NetQuake peers speak IPv4 only.
public struct NetworkAddress: Sendable, Hashable, CustomStringConvertible {
    /// Dotted decimal, such as `192.168.1.4`.
    public var host: String
    public var port: UInt16

    /// `DEFAULTnet_hostport`.
    public static let defaultPort: UInt16 = 26000

    public init(host: String, port: UInt16) {
        self.host = host
        self.port = port
    }

    /// `UDP_AddrToString`: `host:port`.
    public var description: String { "\(host):\(port)" }

    /// `UDP_GetAddrFromName`: a dotted address or a host name, with an optional `:port`, resolved
    /// to IPv4. Returns `nil` when the name does not resolve or the port is not a number.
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

    /// `UDP_Init`'s `my_tcpip_address`: the first IPv4 address of an interface that is up and not
    /// the loopback, as other machines on the network reach this one.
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

    /// `inet_ntop` for an IPv4 address in network byte order.
    private static func text(of address: inout in_addr) -> String? {
        var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        guard inet_ntop(AF_INET, &address, &text, socklen_t(text.count)) != nil else { return nil }
        return String(decoding: text.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// `gethostbyname` for IPv4, through `getaddrinfo`.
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
