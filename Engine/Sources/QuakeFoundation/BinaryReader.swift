// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

/// A bounds-checked, little-endian cursor over immutable bytes.
///
/// Every Quake file format stores fixed-width little-endian fields. A reader can hand out
/// subreaders for a section of the same bytes; their diagnostics still report offsets from the start of the file.
public struct BinaryReader: Sendable {
    public let file: String
    public let section: String
    @usableFromInline let storage: Data
    @usableFromInline let window: Range<Data.Index>
    @usableFromInline var cursor: Data.Index

    public init(_ data: Data, file: String, section: String = "header") {
        self.file = file
        self.section = section
        storage = data
        window = data.startIndex..<data.endIndex
        cursor = data.startIndex
    }

    private init(parent: BinaryReader, window: Range<Data.Index>, section: String) {
        file = parent.file
        self.section = section
        storage = parent.storage
        self.window = window
        cursor = window.lowerBound
    }

    // MARK: Position

    /// The number of bytes visible to this reader.
    public var count: Int { window.count }
    @inlinable public var remainingCount: Int { window.upperBound - cursor }
    public var isAtEnd: Bool { cursor == window.upperBound }
    /// The cursor's distance from the first byte of this reader.
    public var position: Int { cursor - window.lowerBound }
    /// The cursor's distance from the first byte of the file, used in diagnostics.
    @inlinable public var fileOffset: Int { cursor - storage.startIndex }
    /// The bytes visible to this reader. Indices are shared with the original file data.
    public var bytes: Data { storage[window] }

    public mutating func seek(to offset: Int) throws {
        try require((0...count).contains(offset), "seek to \(offset) is outside \(count) bytes")
        cursor = window.lowerBound + offset
    }

    public mutating func skip(_ byteCount: Int) throws {
        try requireAvailable(byteCount)
        cursor += byteCount
    }

    /// Returns a reader limited to `length` bytes starting `offset` bytes after this reader's first byte.
    public func subreader(at offset: Int, length: Int, section: String) throws -> BinaryReader {
        guard offset >= 0, length >= 0, offset <= count, length <= count - offset else {
            throw MalformedDataError(
                file: file, section: section, offset: fileOffset,
                reason: "range \(offset) + \(length) exceeds \(count) bytes")
        }
        let start = window.lowerBound + offset
        return BinaryReader(parent: self, window: start..<start + length, section: section)
    }

    // MARK: Reading

    public func peekByte() -> UInt8? { isAtEnd ? nil : storage[cursor] }

    @inlinable public mutating func readByte() throws -> UInt8 { try read(UInt8.self) }

    public mutating func readBytes(_ byteCount: Int) throws -> Data {
        try requireAvailable(byteCount)
        defer { cursor += byteCount }
        return storage[cursor..<cursor + byteCount]
    }

    public mutating func readByteArray(_ byteCount: Int) throws -> [UInt8] {
        Array(try readBytes(byteCount))
    }

    @inlinable public mutating func read<Value: FixedWidthInteger>(_ type: Value.Type) throws -> Value {
        let size = MemoryLayout<Value>.size
        try requireAvailable(size)
        let rawValue = storage.withUnsafeBytes { buffer in
            buffer.loadUnaligned(fromByteOffset: cursor - storage.startIndex, as: Value.self)
        }
        cursor += size
        return Value(littleEndian: rawValue)
    }

    /// Reads a field of the given width and widens it to `Int`, the type Swift code indexes with.
    @inlinable public mutating func readInt<Value: FixedWidthInteger>(as type: Value.Type) throws -> Int {
        Int(try read(type))
    }

    /// Reads an IEEE 754 single. Quake files never store NaN or infinity, so either one marks corrupt data;
    /// the error points at the float's first byte.
    @inlinable public mutating func readFloat() throws -> Float {
        let start = cursor
        let value = Float(bitPattern: try read(UInt32.self))
        guard value.isFinite else {
            var reader = self
            reader.cursor = start
            throw reader.error("nonfinite float")
        }
        return value
    }

    @inlinable public mutating func readVector3() throws -> SIMD3<Float> {
        SIMD3(try readFloat(), try readFloat(), try readFloat())
    }

    @inlinable public mutating func readVector4() throws -> SIMD4<Float> {
        SIMD4(try readFloat(), try readFloat(), try readFloat(), try readFloat())
    }

    /// Reads a fixed-width, NUL-padded name such as a PAK path or a texture name.
    public mutating func readFixedLengthString(byteCount: Int) throws -> String {
        let field = try readBytes(byteCount)
        return String(decoding: field.prefix { $0 != 0 }, as: UTF8.self)
    }

    /// Consumes a file signature such as `PACK` or `IDPO`.
    /// On a mismatch the error points at the signature's first byte.
    public mutating func expectSignature(_ signature: String) throws {
        let start = self
        let found = try readBytes(signature.utf8.count)
        guard found.elementsEqual(signature.utf8) else {
            throw start.error("expected signature \(signature)")
        }
    }

    // MARK: Validation

    public func error(_ reason: String) -> MalformedDataError {
        MalformedDataError(file: file, section: section, offset: fileOffset, reason: reason)
    }

    public func require(_ condition: Bool, _ reason: @autoclosure () -> String) throws {
        guard condition else { throw error(reason()) }
    }

    /// Validates a record count read from the file before it is used to allocate or loop.
    @discardableResult
    public func validatedCount(_ recordCount: Int, recordSize: Int, allowsZero: Bool = true) throws -> Int {
        let minimum = allowsZero ? 0 : 1
        try require(
            recordCount >= minimum && recordCount <= remainingCount / max(recordSize, 1),
            "invalid count \(recordCount) for \(remainingCount) remaining bytes")
        return recordCount
    }

    /// Validates image dimensions against the bytes that remain and returns the pixel count.
    public func validatedPixelCount(width: Int, height: Int) throws -> Int {
        try require(
            width > 0 && height > 0 && width <= remainingCount / height,
            "invalid image dimensions \(width) × \(height)")
        return width * height
    }

    @inlinable func requireAvailable(_ byteCount: Int) throws {
        try require(
            byteCount >= 0 && byteCount <= remainingCount,
            "expected \(byteCount) bytes, \(remainingCount) remain")
    }
}
