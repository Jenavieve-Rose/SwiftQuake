// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

/// Builds little-endian binary files for tests, so fixtures read like the format they describe.
///
/// Quake's file formats (PAK, WAD, BSP, MDL and the rest) store every number little-endian, so a fixture is
/// built by appending fields in file order. ``count`` gives the offset the next field will land at, which is
/// how a test fills in the offsets and lengths a header holds. When an offset isn't known until later
/// sections are written, ``patch(_:at:)`` overwrites it afterwards.
///
/// ```swift
/// var body = ByteBuilder()
/// body.append(bytes: "hello".utf8)
/// var file = ByteBuilder()
/// file.append(signature: "PACK")
/// file.append(Int32(12 + body.count))  // the directory's offset
/// file.append(Int32(0))  // the directory's length
/// file.append(bytes: body.bytes)
/// let data = file.data
/// ```
public struct ByteBuilder: Sendable {
    /// Everything appended so far, in order.
    public private(set) var bytes: [UInt8] = []

    /// Creates an empty builder.
    public init() {}

    /// The number of bytes appended so far, which is also the offset of the next byte.
    public var count: Int { bytes.count }

    /// The bytes appended so far, as `Data`.
    public var data: Data { Data(bytes) }

    /// Appends an integer in little-endian byte order, using as many bytes as its type has.
    ///
    /// The type decides the width, so write `Int32(5)` for a four-byte field rather than a bare literal.
    ///
    /// - Parameter value: The integer to append.
    public mutating func append<Value: FixedWidthInteger>(_ value: Value) {
        withUnsafeBytes(of: value.littleEndian) { bytes.append(contentsOf: $0) }
    }

    /// Appends a 32-bit floating-point number as its little-endian bit pattern.
    ///
    /// - Parameter value: The number to append.
    public mutating func append(_ value: Float) {
        append(value.bitPattern)
    }

    /// Appends a vector as three 32-bit floats: `x`, then `y`, then `z`.
    ///
    /// - Parameter vector: The vector to append, in 12 bytes.
    public mutating func append(_ vector: SIMD3<Float>) {
        for component in [vector.x, vector.y, vector.z] { append(component) }
    }

    /// Appends bytes exactly as given, with no conversion.
    ///
    /// - Parameter newBytes: The bytes to append, such as another builder's ``bytes`` or a string's `utf8`.
    public mutating func append(bytes newBytes: some Sequence<UInt8>) {
        bytes.append(contentsOf: newBytes)
    }

    /// Appends ASCII text padded with NUL bytes to exactly `byteCount` bytes.
    ///
    /// Text longer than `byteCount` bytes is cut off, so the field never grows. A PAK directory entry's
    /// 56-byte name is a field of this kind.
    ///
    /// ```swift
    /// directory.append("sound/misc/hit.wav", paddedTo: 56)
    /// ```
    ///
    /// - Parameters:
    ///   - text: The text to append, written as its UTF-8 bytes.
    ///   - byteCount: The size of the field in bytes.
    public mutating func append(_ text: String, paddedTo byteCount: Int) {
        let encoded = Array(text.utf8.prefix(byteCount))
        bytes.append(contentsOf: encoded)
        bytes.append(contentsOf: repeatElement(0, count: byteCount - encoded.count))
    }

    /// Appends ASCII text with no terminator, such as a four-byte file signature.
    ///
    /// ```swift
    /// file.append(signature: "PACK")
    /// ```
    ///
    /// - Parameter signature: The text to append, written as its UTF-8 bytes.
    public mutating func append(signature: String) {
        bytes.append(contentsOf: signature.utf8)
    }

    /// Overwrites an integer already written, for offsets known only after later sections.
    ///
    /// The value is written little-endian, in as many bytes as its type has, over the bytes starting at
    /// `offset`. Those bytes must already exist; the builder doesn't grow.
    ///
    /// ```swift
    /// let slot = file.count
    /// file.append(Int32(0))  // placeholder
    /// // …append the section the offset points at…
    /// file.patch(Int32(sectionOffset), at: slot)
    /// ```
    ///
    /// - Parameters:
    ///   - value: The integer to write.
    ///   - offset: The position of its first byte, from the start of ``bytes``.
    /// - Precondition: `offset` plus the value's size is no more than ``count``.
    public mutating func patch<Value: FixedWidthInteger>(_ value: Value, at offset: Int) {
        withUnsafeBytes(of: value.littleEndian) { encoded in
            bytes.replaceSubrange(offset..<offset + encoded.count, with: encoded)
        }
    }

    /// Appends zero bytes until ``count`` is a multiple of `alignment`.
    ///
    /// Nothing is appended when ``count`` already is one.
    ///
    /// - Parameter alignment: The size to round up to, in bytes. It must be greater than 0.
    public mutating func pad(toMultipleOf alignment: Int) {
        while !bytes.count.isMultiple(of: alignment) { bytes.append(0) }
    }
}
