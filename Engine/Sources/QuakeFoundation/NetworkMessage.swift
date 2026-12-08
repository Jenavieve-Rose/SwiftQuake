// SPDX-License-Identifier: GPL-2.0-or-later
// Field encodings follow id Software's WinQuake common.c (MSG_Read* and MSG_Write*).

/// Errors raised while reading or writing a protocol 15 message.
public enum NetworkMessageError: Error, Equatable, Sendable {
    case truncated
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

    /// Reads a string the way `MSG_ReadString` does.
    ///
    /// The string ends at a zero byte or at byte 255, which C reads as the signed `char` -1 and takes for the
    /// end of the message. Both are consumed. A string longer than `maximumStringLength` is cut there and the
    /// rest is left for the next read. Running out of bytes is an error, as WinQuake's bad-read flag is.
    public mutating func readString() throws(NetworkMessageError) -> String {
        var end = offset
        while end - offset < NetworkMessage.maximumStringLength {
            guard end < bytes.count else { throw .truncated }
            if NetworkMessage.isStringTerminator(bytes[end]) { break }
            end += 1
        }
        let text = NetworkMessage.text(from: bytes[offset..<end])
        let terminatorWasRead = end < bytes.count && NetworkMessage.isStringTerminator(bytes[end])
        offset = terminatorWasRead ? end + 1 : end
        return text
    }
}

/// Text on the wire is 8-bit: bytes 128–255 draw the console font's second (gold and red) half.
/// Each byte maps to the Unicode scalar with the same number, so no byte is lost in a `String`.
public enum NetworkMessage {
    /// `MSG_ReadString` reads into a 2048-byte buffer, leaving room for the terminator.
    public static let maximumStringLength = 2047

    static func isStringTerminator(_ byte: UInt8) -> Bool { byte == 0 || byte == 0xff }

    public static func text(from bytes: some Sequence<UInt8>) -> String {
        String(String.UnicodeScalarView(bytes.map { Unicode.Scalar($0) }))
    }

    /// The bytes of 8-bit text, or `nil` if a character lies outside 0–255.
    public static func bytes(of text: String) -> [UInt8]? {
        var bytes: [UInt8] = []
        for scalar in text.unicodeScalars {
            guard let byte = UInt8(exactly: scalar.value) else { return nil }
            bytes.append(byte)
        }
        return bytes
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

    /// Writes 8-bit text and its terminator. Text with a zero byte or a character above 255 cannot be sent.
    public mutating func writeString(_ value: String) throws(NetworkMessageError) {
        guard let encoded = NetworkMessage.bytes(of: value), !encoded.contains(0) else {
            throw .unrepresentableValue
        }
        bytes.append(contentsOf: encoded)
        bytes.append(0)
    }

    public var count: Int { bytes.count }
    public var isEmpty: Bool { bytes.isEmpty }

    /// `SZ_Clear`.
    public mutating func clear() {
        bytes.removeAll(keepingCapacity: true)
    }

    /// `SZ_Write`: raw bytes, such as another message or 8-bit text with its terminator.
    public mutating func writeBytes(_ newBytes: some Sequence<UInt8>) {
        bytes.append(contentsOf: newBytes)
    }

    /// `MSG_WriteString` of 8-bit text that may hold any byte: the bytes and a terminator.
    public mutating func writeString(bytes text: some Sequence<UInt8>) {
        bytes.append(contentsOf: text)
        bytes.append(0)
    }

    /// `MSG_WriteCoord` as the C engine runs it on Apple silicon: the conversion to `int`
    /// saturates and NaN becomes 0, so every value can be written.
    public mutating func writeCoordinate(converting value: Float) {
        write(Int16(truncatingIfNeeded: Int32(saturating: value * 8)))
    }

    /// `MSG_WriteAngle` as the C engine runs it: `((int)f * 256 / 360) & 255`, wrapping on overflow.
    public mutating func writeAngle(converting degrees: Float) {
        write(UInt8(truncatingIfNeeded: (Int32(saturating: degrees) &* 256) / 360))
    }
}
