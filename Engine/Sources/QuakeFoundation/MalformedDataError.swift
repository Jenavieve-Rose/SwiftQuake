// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

/// A decoding failure that names the file, the section being read and the byte offset within the file.
public struct MalformedDataError: Error, Equatable, Sendable, CustomStringConvertible, LocalizedError {
    public let file: String
    public let section: String
    public let offset: Int
    public let reason: String

    public init(file: String, section: String, offset: Int, reason: String) {
        self.file = file
        self.section = section
        self.offset = offset
        self.reason = reason
    }

    public var description: String { "\(file) [\(section), byte \(offset)]: \(reason)" }
    public var errorDescription: String? { description }
}
