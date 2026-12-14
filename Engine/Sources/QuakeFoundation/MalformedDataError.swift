// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

/// A decoding failure that names the file, the section being read and the byte offset within the file.
///
/// ``BinaryReader`` and the loaders built on it throw this when a file is truncated, has an impossible count or
/// size, or fails a check. The four fields say where and why; ``description`` joins them into one line such as
/// `maps/start.bsp [entities, byte 1042]: expected 12 bytes, 4 remain`, which is also the localised
/// description shown to the player.
///
/// ```swift
/// do {
///     try reader.expectSignature("PACK")
/// } catch let error as MalformedDataError {
///     print(error.file, error.offset, error.reason)
/// }
/// ```
public struct MalformedDataError: Error, Equatable, Sendable, CustomStringConvertible, LocalizedError {
    /// The name of the file that failed to decode.
    public let file: String

    /// The part of the file being read when the failure happened, such as `"header"` or a lump's name.
    public let section: String

    /// The byte offset in the file where the problem was found, counted from the file's first byte.
    public let offset: Int

    /// What is wrong with the data, in words.
    public let reason: String

    /// Creates an error from where and why a file failed to decode.
    ///
    /// - Parameters:
    ///   - file: The file's name.
    ///   - section: The part of the file being read.
    ///   - offset: The byte offset from the start of the file.
    ///   - reason: What is wrong with the data.
    public init(file: String, section: String, offset: Int, reason: String) {
        self.file = file
        self.section = section
        self.offset = offset
        self.reason = reason
    }

    public var description: String { "\(file) [\(section), byte \(offset)]: \(reason)" }
    /// The same one-line text as ``description``, for `LocalizedError`.
    public var errorDescription: String? { description }
}
