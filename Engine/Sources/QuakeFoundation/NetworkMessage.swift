// SPDX-License-Identifier: GPL-2.0-or-later
// Field encodings follow id Software's WinQuake common.c (MSG_Read* and MSG_Write*).

/// Errors raised while reading or writing a protocol 15 message.
public enum NetworkMessageError: Error, Equatable, Sendable {
    case truncated
    case unterminatedString
    case unrepresentableValue
}

/// Reads protocol 15 message fields. A failed read leaves the cursor where it was.
public struct NetworkMessageReader: Sendable {
    private let bytes: [UInt8]
    public private(set) var offset = 0

    public init(_ bytes: [UInt8]) {
        self.bytes = bytes
    }

    public var remainingCount: Int { bytes.count - offset }
    public var isAtEnd: Bool { offset == bytes.count }

    public mutating func read<Value: FixedWidthInteger>(_ type: Value.Type) throws(NetworkMessageError) -> Value {
        let size = MemoryLayout<Value>.size
        guard size <= remainingCount else { throw .truncated }
        var value: Value = 0
        for byteIndex in 0..<size {
            value |= Value(truncatingIfNeeded: bytes[offset + byteIndex]) << (8 * byteIndex)
        }
        offset += size
        return value
    }

    public mutating func readFloat() throws(NetworkMessageError) -> Float {
        Float(bitPattern: try read(UInt32.self))
    }

    /// A coordinate is a signed 16-bit count of eighth units.
    public mutating func readCoordinate() throws(NetworkMessageError) -> Float {
        Float(try read(Int16.self)) / 8
    }

    /// An angle is a signed byte in 256ths of a full turn.
    public mutating func readAngle() throws(NetworkMessageError) -> Float {
        Float(try read(Int8.self)) * (360 / 256)
    }

    public mutating func readString() throws(NetworkMessageError) -> String {
        guard let terminator = bytes[offset...].firstIndex(of: 0) else { throw .unterminatedString }
        defer { offset = terminator + 1 }
        return String(decoding: bytes[offset..<terminator], as: UTF8.self)
    }
}

/// Writes protocol 15 message fields with the same truncation rules as WinQuake.
public struct NetworkMessageWriter: Sendable {
    public private(set) var bytes: [UInt8] = []

    public init() {}

    public mutating func write<Value: FixedWidthInteger>(_ value: Value) {
        for byteIndex in 0..<MemoryLayout<Value>.size {
            bytes.append(UInt8(truncatingIfNeeded: value >> (8 * byteIndex)))
        }
    }

    public mutating func writeFloat(_ value: Float) {
        write(value.bitPattern)
    }

    /// Truncates toward zero to eighth units, then wraps to 16 bits like the C cast chain.
    public mutating func writeCoordinate(_ value: Float) throws(NetworkMessageError) {
        guard let eighths = Int32(exactly: (value * 8).rounded(.towardZero)) else { throw .unrepresentableValue }
        write(Int16(truncatingIfNeeded: eighths))
    }

    /// Truncates toward zero to whole degrees, then scales to 256ths of a turn and wraps to one byte.
    public mutating func writeAngle(_ degrees: Float) throws(NetworkMessageError) {
        guard let wholeDegrees = Int32(exactly: degrees.rounded(.towardZero)) else { throw .unrepresentableValue }
        write(UInt8(truncatingIfNeeded: Int64(wholeDegrees) * 256 / 360))
    }

    public mutating func writeString(_ value: String) throws(NetworkMessageError) {
        guard !value.utf8.contains(0) else { throw .unrepresentableValue }
        bytes.append(contentsOf: value.utf8)
        bytes.append(0)
    }
}
