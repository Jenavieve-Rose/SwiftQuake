// SPDX-License-Identifier: GPL-2.0-or-later

/// A server message the client cannot accept: truncated, out of range, or out of order.
///
/// It carries only the reason. `DemoPlayer` and other message sources add the file, record and byte offset
/// when they turn it into a `MalformedDataError`.
public struct ProtocolViolation: Error, Equatable, Sendable, CustomStringConvertible {
    public let reason: String

    public init(_ reason: String) {
        self.reason = reason
    }

    public var description: String { reason }

    static let truncated = ProtocolViolation("message ends in the middle of a field")
}
