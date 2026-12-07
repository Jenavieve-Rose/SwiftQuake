// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

/// Builds little-endian binary files for tests, so fixtures read like the format they describe.
public struct ByteBuilder: Sendable {
    public private(set) var bytes: [UInt8] = []

    public init() {}

    public var count: Int { bytes.count }
    public var data: Data { Data(bytes) }

    public mutating func append<Value: FixedWidthInteger>(_ value: Value) {
        withUnsafeBytes(of: value.littleEndian) { bytes.append(contentsOf: $0) }
    }

    public mutating func append(_ value: Float) {
        append(value.bitPattern)
    }

    public mutating func append(_ vector: SIMD3<Float>) {
        for component in [vector.x, vector.y, vector.z] { append(component) }
    }

    public mutating func append(bytes newBytes: some Sequence<UInt8>) {
        bytes.append(contentsOf: newBytes)
    }

    /// Appends ASCII text padded with NUL bytes to exactly `byteCount` bytes.
    public mutating func append(_ text: String, paddedTo byteCount: Int) {
        let encoded = Array(text.utf8.prefix(byteCount))
        bytes.append(contentsOf: encoded)
        bytes.append(contentsOf: repeatElement(0, count: byteCount - encoded.count))
    }

    /// Appends ASCII text with no terminator, such as a four-byte file signature.
    public mutating func append(signature: String) {
        bytes.append(contentsOf: signature.utf8)
    }

    /// Overwrites a 32-bit value already written, for offsets known only after later sections.
    public mutating func patch<Value: FixedWidthInteger>(_ value: Value, at offset: Int) {
        withUnsafeBytes(of: value.littleEndian) { encoded in
            bytes.replaceSubrange(offset..<offset + encoded.count, with: encoded)
        }
    }

    public mutating func pad(toMultipleOf alignment: Int) {
        while !bytes.count.isMultiple(of: alignment) { bytes.append(0) }
    }
}
