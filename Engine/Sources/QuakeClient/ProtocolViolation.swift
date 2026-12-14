// SPDX-License-Identifier: GPL-2.0-or-later

/// A server message the client cannot accept: truncated, out of range, or out of order.
///
/// It carries only the reason. `DemoPlayer` and other message sources add the file, record and byte offset
/// when they turn it into a `MalformedDataError`.
///
/// ```swift
/// guard count <= maximum else { throw ProtocolViolation("too many entities") }
/// ```
public struct ProtocolViolation: Error, Equatable, Sendable, CustomStringConvertible {
    /// A short description of what was wrong with the message.
    public let reason: String

    /// Creates a violation with a description of what was wrong.
    ///
    /// - Parameter reason: A short description of what was wrong with the message.
    public init(_ reason: String) {
        self.reason = reason
    }

    public var description: String { reason }

    /// The violation for a message that ends before a field it promised is complete.
    static let truncated = ProtocolViolation("message ends in the middle of a field")
}
