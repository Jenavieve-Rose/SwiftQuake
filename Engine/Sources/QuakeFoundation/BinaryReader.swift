// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

/// A bounds-checked, little-endian cursor over immutable bytes.
///
/// Every Quake file format stores fixed-width little-endian fields. Every loader (PAK, BSP, MDL, WAD, LMP and
/// the rest) reads its file through one of these, so a truncated or corrupt file throws a
/// ``MalformedDataError`` that names the file, the section and the byte offset instead of trapping.
///
/// A reader sees a window of the bytes it was made from and keeps a cursor inside that window. Reading moves
/// the cursor forward; ``seek(to:)`` and ``skip(_:)`` move it explicitly. ``subreader(at:length:section:)``
/// hands out a reader limited to a section of the same bytes, with its own cursor, and its diagnostics still
/// report offsets from the start of the file. The reader is a value type, so copying it saves a position.
///
/// The number-reading methods are `@inlinable`, because the loaders in other modules call them for every
/// field of a large map. That is why the stored bytes and the cursor are `@usableFromInline` and not private.
///
/// ```swift
/// var reader = BinaryReader(data, file: "maps/start.bsp")
/// let version = try reader.readInt(as: Int32.self)
/// var entities = try reader.subreader(at: 8, length: 1_024, section: "entities")
/// let origin = try entities.readVector3()
/// ```
public struct BinaryReader: Sendable {
    /// The name of the file being read, as it appears in diagnostics.
    public let file: String

    /// The name of the section this reader covers, as it appears in diagnostics.
    ///
    /// A reader made with ``init(_:file:section:)`` is named `"header"` unless the caller says otherwise; a
    /// subreader has the name its caller gave it.
    public let section: String

    /// All of the file's bytes, shared by this reader and every subreader made from it.
    @usableFromInline let storage: Data

    /// The range of ``storage`` indices this reader may read: the whole file, or a subreader's section.
    @usableFromInline let window: Range<Data.Index>

    /// The index in ``storage`` of the next byte to read, always inside ``window`` or at its upper bound.
    @usableFromInline var cursor: Data.Index

    /// Creates a reader over all of `data`, with the cursor at the first byte.
    ///
    /// - Parameters:
    ///   - data: The bytes to read.
    ///   - file: The file's name, reported in every ``MalformedDataError`` this reader throws.
    ///   - section: The name reported for what is being read; defaults to `"header"`.
    public init(_ data: Data, file: String, section: String = "header") {
        self.file = file
        self.section = section
        storage = data
        window = data.startIndex..<data.endIndex
        cursor = data.startIndex
    }

    /// Creates a reader over part of another reader's bytes, with the cursor at the start of that part.
    ///
    /// - Parameters:
    ///   - parent: The reader whose bytes and file name are shared.
    ///   - window: The range of `parent`'s storage indices the new reader may read. The caller has already
    ///     checked it lies inside `parent`'s own window.
    ///   - section: The name reported for what the new reader covers.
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

    /// The number of bytes between the cursor and the end of this reader.
    @inlinable public var remainingCount: Int { window.upperBound - cursor }

    /// A Boolean value that indicates whether the cursor has reached the end of this reader.
    public var isAtEnd: Bool { cursor == window.upperBound }

    /// The cursor's distance from the first byte of this reader.
    public var position: Int { cursor - window.lowerBound }

    /// The cursor's distance from the first byte of the file, used in diagnostics.
    @inlinable public var fileOffset: Int { cursor - storage.startIndex }

    /// The bytes visible to this reader.
    ///
    /// Indices are shared with the original file data.
    public var bytes: Data { storage[window] }

    /// Moves the cursor to `offset` bytes after this reader's first byte.
    ///
    /// An offset equal to ``count`` is allowed and leaves the reader at its end.
    ///
    /// ```swift
    /// try reader.seek(to: directoryOffset)
    /// ```
    ///
    /// - Parameter offset: The new position, from 0 to ``count``.
    /// - Throws: ``MalformedDataError`` when `offset` is negative or beyond ``count``.
    public mutating func seek(to offset: Int) throws {
        try require((0...count).contains(offset), "seek to \(offset) is outside \(count) bytes")
        cursor = window.lowerBound + offset
    }

    /// Moves the cursor forward over `byteCount` bytes without reading them.
    ///
    /// ```swift
    /// try reader.skip(4)  // a field the loader ignores
    /// ```
    ///
    /// - Parameter byteCount: The number of bytes to pass over.
    /// - Throws: ``MalformedDataError`` when `byteCount` is negative or more than ``remainingCount``.
    public mutating func skip(_ byteCount: Int) throws {
        try requireAvailable(byteCount)
        cursor += byteCount
    }

    /// Returns a reader limited to `length` bytes starting `offset` bytes after this reader's first byte.
    ///
    /// The new reader has its own cursor at its first byte; this reader's cursor doesn't move. Offsets in the
    /// new reader's diagnostics still count from the start of the file.
    ///
    /// ```swift
    /// var textures = try reader.subreader(at: lumpOffset, length: lumpLength, section: "textures")
    /// ```
    ///
    /// - Parameters:
    ///   - offset: Where the section starts, in bytes after this reader's first byte.
    ///   - length: The section's size in bytes.
    ///   - section: The name the new reader reports in diagnostics.
    /// - Returns: A reader over those bytes.
    /// - Throws: ``MalformedDataError`` when `offset` or `length` is negative or the section runs past the end
    ///   of this reader. The error reports `section` and this reader's current file offset.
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

    /// Reads one byte and moves the cursor past it.
    ///
    /// - Returns: The byte.
    /// - Throws: ``MalformedDataError`` when the reader is at its end.
    @inlinable public mutating func readByte() throws -> UInt8 { try read(UInt8.self) }

    /// Reads `byteCount` bytes and moves the cursor past them.
    ///
    /// - Parameter byteCount: The number of bytes to read.
    /// - Returns: The bytes, sharing indices with the original file data.
    /// - Throws: ``MalformedDataError`` when `byteCount` is negative or more than ``remainingCount``.
    public mutating func readBytes(_ byteCount: Int) throws -> Data {
        try requireAvailable(byteCount)
        defer { cursor += byteCount }
        return storage[cursor..<cursor + byteCount]
    }

    /// Reads `byteCount` bytes into an array and moves the cursor past them.
    ///
    /// - Parameter byteCount: The number of bytes to read.
    /// - Returns: The bytes, indexed from 0.
    /// - Throws: ``MalformedDataError`` when `byteCount` is negative or more than ``remainingCount``.
    public mutating func readByteArray(_ byteCount: Int) throws -> [UInt8] {
        Array(try readBytes(byteCount))
    }

    /// Reads a little-endian integer of the given type and moves the cursor past it.
    ///
    /// ```swift
    /// let lumpOffset = try reader.read(Int32.self)
    /// ```
    ///
    /// - Parameter type: The integer type to read; its size sets how many bytes are consumed.
    /// - Returns: The value, converted from little-endian to the machine's byte order.
    /// - Throws: ``MalformedDataError`` when fewer bytes than the type's size remain.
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
    ///
    /// ```swift
    /// let faceCount = try reader.readInt(as: UInt16.self)
    /// ```
    ///
    /// - Parameter type: The integer type of the field on disk.
    /// - Returns: The field's value as an `Int`.
    /// - Throws: ``MalformedDataError`` when fewer bytes than the type's size remain.
    @inlinable public mutating func readInt<Value: FixedWidthInteger>(as type: Value.Type) throws -> Int {
        Int(try read(type))
    }

    /// Reads a little-endian IEEE 754 single and moves the cursor past it.
    ///
    /// Quake files never store NaN or infinity, so either one marks corrupt data; the error points at the
    /// float's first byte. The reader is copied only to build that error, because copying it for every float
    /// slowed the loading of large maps.
    ///
    /// - Returns: The float.
    /// - Throws: ``MalformedDataError`` when fewer than four bytes remain or the value is NaN or infinite.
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

    /// Reads three floats, in x, y, z order.
    ///
    /// - Returns: The vector.
    /// - Throws: ``MalformedDataError`` when the bytes run out or a component is NaN or infinite.
    @inlinable public mutating func readVector3() throws -> SIMD3<Float> {
        SIMD3(try readFloat(), try readFloat(), try readFloat())
    }

    /// Reads four floats, in x, y, z, w order.
    ///
    /// - Returns: The vector.
    /// - Throws: ``MalformedDataError`` when the bytes run out or a component is NaN or infinite.
    @inlinable public mutating func readVector4() throws -> SIMD4<Float> {
        SIMD4(try readFloat(), try readFloat(), try readFloat(), try readFloat())
    }

    /// Reads a fixed-width, NUL-padded name such as a PAK path or a texture name.
    ///
    /// The whole field is consumed. The text ends at the first zero byte, and the bytes are decoded as UTF-8.
    ///
    /// ```swift
    /// let name = try reader.readFixedLengthString(byteCount: 56)  // a PAK directory entry
    /// ```
    ///
    /// - Parameter byteCount: The size of the field on disk, including its padding.
    /// - Returns: The text before the first zero byte.
    /// - Throws: ``MalformedDataError`` when `byteCount` is negative or more than ``remainingCount``.
    public mutating func readFixedLengthString(byteCount: Int) throws -> String {
        let field = try readBytes(byteCount)
        return String(decoding: field.prefix { $0 != 0 }, as: UTF8.self)
    }

    /// Consumes a file signature such as `PACK` or `IDPO`.
    ///
    /// On a mismatch the error points at the signature's first byte.
    ///
    /// ```swift
    /// try reader.expectSignature("PACK")
    /// ```
    ///
    /// - Parameter signature: The text the file must start with here; its UTF-8 bytes are compared.
    /// - Throws: ``MalformedDataError`` when the bytes run out or they differ from `signature`.
    public mutating func expectSignature(_ signature: String) throws {
        let start = self
        let found = try readBytes(signature.utf8.count)
        guard found.elementsEqual(signature.utf8) else {
            throw start.error("expected signature \(signature)")
        }
    }

    // MARK: Validation

    /// Returns a ``MalformedDataError`` for the cursor's current place in the file.
    ///
    /// - Parameter reason: What is wrong with the data.
    /// - Returns: An error carrying ``file``, ``section``, ``fileOffset`` and `reason`.
    public func error(_ reason: String) -> MalformedDataError {
        MalformedDataError(file: file, section: section, offset: fileOffset, reason: reason)
    }

    /// Throws an error for the current place when a condition about the data doesn't hold.
    ///
    /// ```swift
    /// try reader.require(version == 29, "unsupported version \(version)")
    /// ```
    ///
    /// - Parameters:
    ///   - condition: What must be true of the data.
    ///   - reason: Describes the failure. It is evaluated only when `condition` is `false`.
    /// - Throws: ``MalformedDataError`` built by ``error(_:)`` when `condition` is `false`.
    public func require(_ condition: Bool, _ reason: @autoclosure () -> String) throws {
        guard condition else { throw error(reason()) }
    }

    /// Validates a record count read from the file before it is used to allocate or loop.
    ///
    /// The count is accepted only when that many records of `recordSize` bytes fit in the bytes that remain,
    /// so a corrupt count can't make a loader allocate or loop far past the data.
    ///
    /// ```swift
    /// let count = try reader.validatedCount(lumpLength / 8, recordSize: 8)
    /// ```
    ///
    /// - Parameters:
    ///   - recordCount: The count the file claims.
    ///   - recordSize: The size of one record in bytes; a value below 1 is treated as 1.
    ///   - allowsZero: Whether a count of 0 is valid. Defaults to `true`.
    /// - Returns: `recordCount`, unchanged. The result may be ignored.
    /// - Throws: ``MalformedDataError`` when the count is negative, is 0 and `allowsZero` is `false`, or
    ///   needs more than ``remainingCount`` bytes.
    @discardableResult
    public func validatedCount(_ recordCount: Int, recordSize: Int, allowsZero: Bool = true) throws -> Int {
        let minimum = allowsZero ? 0 : 1
        try require(
            recordCount >= minimum && recordCount <= remainingCount / max(recordSize, 1),
            "invalid count \(recordCount) for \(remainingCount) remaining bytes")
        return recordCount
    }

    /// Validates image dimensions against the bytes that remain and returns the pixel count.
    ///
    /// Each pixel is taken to be one byte, as in Quake's palettised images.
    ///
    /// ```swift
    /// let pixels = try reader.validatedPixelCount(width: width, height: height)
    /// let image = try reader.readByteArray(pixels)
    /// ```
    ///
    /// - Parameters:
    ///   - width: The image width in pixels.
    ///   - height: The image height in pixels.
    /// - Returns: `width * height`.
    /// - Throws: ``MalformedDataError`` when either dimension isn't positive or the pixels need more than
    ///   ``remainingCount`` bytes.
    public func validatedPixelCount(width: Int, height: Int) throws -> Int {
        try require(
            width > 0 && height > 0 && width <= remainingCount / height,
            "invalid image dimensions \(width) × \(height)")
        return width * height
    }

    /// Throws unless `byteCount` bytes are left to read.
    ///
    /// - Parameter byteCount: The number of bytes about to be consumed.
    /// - Throws: ``MalformedDataError`` when `byteCount` is negative or more than ``remainingCount``.
    @inlinable func requireAvailable(_ byteCount: Int) throws {
        try require(
            byteCount >= 0 && byteCount <= remainingCount,
            "expected \(byteCount) bytes, \(remainingCount) remain")
    }
}
