// SPDX-License-Identifier: GPL-2.0-or-later
// Field encodings follow id Software's WinQuake common.c (MSG_Read* and MSG_Write*).

/// Errors raised while reading or writing a protocol 15 message.
///
/// ``NetworkMessageReader`` throws ``truncated`` and ``NetworkMessageWriter`` throws
/// ``unrepresentableValue``; both are typed throws, so a caller's `catch` sees one of these two cases.
public enum NetworkMessageError: Error, Equatable, Sendable {
    /// The message ended before the field being read did.
    case truncated

    /// A value can't be written in the protocol's format: a number too large to convert, or text with a
    /// zero byte or a character above 255.
    case unrepresentableValue
}

/// Reads protocol 15 message fields.
///
/// A failed read leaves the cursor where it was.
///
/// A reader walks over a copy of a message's bytes from the first to the last, one field at a time. All
/// multi-byte integers are little-endian. The field encodings follow WinQuake's `MSG_Read*` functions in
/// `common.c`.
///
/// ```swift
/// var reader = NetworkMessageReader(packet)
/// let command = try reader.read(UInt8.self)
/// let origin = try reader.readCoordinate()
/// let text = try reader.readString()
/// ```
public struct NetworkMessageReader: Sendable {
    /// The whole message.
    private let bytes: [UInt8]

    /// The index in the message of the next byte to read.
    public private(set) var offset = 0

    /// Creates a reader positioned at the start of a message.
    ///
    /// - Parameter bytes: The message's bytes.
    public init(_ bytes: [UInt8]) {
        self.bytes = bytes
    }

    /// The number of bytes not yet read.
    public var remainingCount: Int { bytes.count - offset }

    /// A Boolean value that indicates whether every byte has been read.
    public var isAtEnd: Bool { offset == bytes.count }

    /// Reads a little-endian integer of the width of `type`.
    ///
    /// ```swift
    /// let entity = try reader.read(UInt16.self)
    /// ```
    ///
    /// - Parameter type: The integer type to read; its size sets how many bytes are consumed.
    /// - Returns: The integer, sign-extended for a signed type.
    /// - Throws: ``NetworkMessageError/truncated`` when fewer bytes remain than the type's size.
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

    /// Reads a 32-bit float from its little-endian bit pattern (`MSG_ReadFloat`).
    ///
    /// - Returns: The float.
    /// - Throws: ``NetworkMessageError/truncated`` when fewer than four bytes remain.
    public mutating func readFloat() throws(NetworkMessageError) -> Float {
        Float(bitPattern: try read(UInt32.self))
    }

    /// Reads a coordinate, a signed 16-bit count of eighth units (`MSG_ReadCoord`).
    ///
    /// - Returns: The coordinate in world units, from -4096 to just under 4096.
    /// - Throws: ``NetworkMessageError/truncated`` when fewer than two bytes remain.
    public mutating func readCoordinate() throws(NetworkMessageError) -> Float {
        Float(try read(Int16.self)) / 8
    }

    /// Reads an angle, a signed byte in 256ths of a full turn (`MSG_ReadAngle`).
    ///
    /// - Returns: The angle in degrees, from -180 to just under 180.
    /// - Throws: ``NetworkMessageError/truncated`` when no byte remains.
    public mutating func readAngle() throws(NetworkMessageError) -> Float {
        Float(try read(Int8.self)) * (360 / 256)
    }

    /// Reads a string the way `MSG_ReadString` does.
    ///
    /// The string ends at a zero byte or at byte 255, which C reads as the signed `char` -1 and takes for the
    /// end of the message. Both are consumed. A string longer than `maximumStringLength` is cut there and the
    /// rest is left for the next read. Running out of bytes is an error, as WinQuake's bad-read flag is.
    ///
    /// ```swift
    /// let levelName = try reader.readString()
    /// ```
    ///
    /// - Returns: The text, with each byte as the Unicode scalar of the same number.
    /// - Throws: ``NetworkMessageError/truncated`` when the message ends before a terminator or
    ///   ``NetworkMessage/maximumStringLength`` bytes.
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
///
/// Each byte maps to the Unicode scalar with the same number, so no byte is lost in a `String`.
///
/// This type has no cases; it is a namespace for the text conversions that ``NetworkMessageReader`` and
/// ``NetworkMessageWriter`` share, and for the string length limit.
///
/// ```swift
/// let bytes = NetworkMessage.bytes(of: "e1m1")   // [101, 49, 109, 49]
/// let text = NetworkMessage.text(from: [101, 49, 109, 49])   // "e1m1"
/// ```
public enum NetworkMessage {
    /// `MSG_ReadString` reads into a 2048-byte buffer, leaving room for the terminator.
    public static let maximumStringLength = 2047

    /// Returns `true` if `byte` ends a string on the wire; otherwise, `false`.
    ///
    /// Zero ends a string, and so does 255, which C reads as the signed `char` -1.
    ///
    /// - Parameter byte: The byte to test.
    /// - Returns: Whether the byte is a terminator.
    static func isStringTerminator(_ byte: UInt8) -> Bool { byte == 0 || byte == 0xff }

    /// Returns the text whose characters have the numbers of `bytes`.
    ///
    /// ```swift
    /// NetworkMessage.text(from: [72, 105])   // "Hi"
    /// ```
    ///
    /// - Parameter bytes: The 8-bit characters, without a terminator.
    /// - Returns: A string with one Unicode scalar for each byte, in order.
    public static func text(from bytes: some Sequence<UInt8>) -> String {
        String(String.UnicodeScalarView(bytes.map { Unicode.Scalar($0) }))
    }

    /// Returns the bytes of 8-bit text, or `nil` if a character lies outside 0–255.
    ///
    /// The result has no terminator, and a zero character is converted like any other.
    ///
    /// ```swift
    /// NetworkMessage.bytes(of: "Hi")   // [72, 105]
    /// ```
    ///
    /// - Parameter text: The text to convert.
    /// - Returns: One byte for each Unicode scalar, or `nil` when a scalar's value is above 255.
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
///
/// A writer collects a message's bytes in order; read them from ``bytes`` when the message is complete.
/// Multi-byte integers are little-endian. The field encodings follow WinQuake's `MSG_Write*` and `SZ_*`
/// functions in `common.c`. The throwing coordinate and angle writers refuse values that don't fit; the
/// `converting` variants write any value, as the C engine does.
///
/// ```swift
/// var message = NetworkMessageWriter()
/// message.write(UInt8(2))
/// try message.writeCoordinate(512)
/// try message.writeString("reconnect\n")
/// let packet = message.bytes
/// ```
public struct NetworkMessageWriter: Sendable {
    /// The bytes written so far, in message order.
    public private(set) var bytes: [UInt8] = []

    /// Creates an empty message.
    public init() {}

    /// Appends an integer in little-endian order, truncated to the width of its type.
    ///
    /// ```swift
    /// message.write(UInt16(entity))
    /// ```
    ///
    /// - Parameter value: The integer to append; its type's size sets how many bytes are written.
    public mutating func write<Value: FixedWidthInteger>(_ value: Value) {
        for byteIndex in 0..<MemoryLayout<Value>.size {
            bytes.append(UInt8(truncatingIfNeeded: value >> (8 * byteIndex)))
        }
    }

    /// Appends a float as its 32-bit little-endian bit pattern (`MSG_WriteFloat`).
    ///
    /// - Parameter value: The float to append.
    public mutating func writeFloat(_ value: Float) {
        write(value.bitPattern)
    }

    /// Appends a coordinate, truncated toward zero to eighth units and wrapped to 16 bits.
    ///
    /// The wrap matches the C cast chain in `MSG_WriteCoord`, so a value beyond ±4096 comes out as its
    /// wrapped value instead of an error. Only a value too large for a 32-bit count of eighths throws.
    ///
    /// - Parameter value: The coordinate in world units.
    /// - Throws: ``NetworkMessageError/unrepresentableValue`` when `value` is NaN or its eighths don't fit
    ///   in 32 bits.
    public mutating func writeCoordinate(_ value: Float) throws(NetworkMessageError) {
        guard let eighths = Int32(exactly: (value * 8).rounded(.towardZero)) else { throw .unrepresentableValue }
        write(Int16(truncatingIfNeeded: eighths))
    }

    /// Appends an angle, truncated toward zero to whole degrees, scaled to 256ths of a turn and wrapped to
    /// one byte.
    ///
    /// - Parameter degrees: The angle in degrees.
    /// - Throws: ``NetworkMessageError/unrepresentableValue`` when `degrees` is NaN or its whole degrees
    ///   don't fit in 32 bits.
    public mutating func writeAngle(_ degrees: Float) throws(NetworkMessageError) {
        guard let wholeDegrees = Int32(exactly: degrees.rounded(.towardZero)) else { throw .unrepresentableValue }
        write(UInt8(truncatingIfNeeded: Int64(wholeDegrees) * 256 / 360))
    }

    /// Appends 8-bit text and a zero terminator (`MSG_WriteString`).
    ///
    /// Text with a zero character or a character above 255 can't be sent, and nothing is written for it.
    ///
    /// - Parameter value: The text to append.
    /// - Throws: ``NetworkMessageError/unrepresentableValue`` when the text has a zero character or one
    ///   above 255.
    public mutating func writeString(_ value: String) throws(NetworkMessageError) {
        guard let encoded = NetworkMessage.bytes(of: value), !encoded.contains(0) else {
            throw .unrepresentableValue
        }
        bytes.append(contentsOf: encoded)
        bytes.append(0)
    }

    /// The number of bytes written so far.
    public var count: Int { bytes.count }

    /// A Boolean value that indicates whether nothing has been written.
    public var isEmpty: Bool { bytes.isEmpty }

    /// Removes every byte, keeping the storage for the next message (`SZ_Clear`).
    public mutating func clear() {
        bytes.removeAll(keepingCapacity: true)
    }

    /// Appends raw bytes, such as another message or 8-bit text with its terminator (`SZ_Write`).
    ///
    /// - Parameter newBytes: The bytes to append, unchanged.
    public mutating func writeBytes(_ newBytes: some Sequence<UInt8>) {
        bytes.append(contentsOf: newBytes)
    }

    /// Appends 8-bit text that may hold any byte, then a terminator (`MSG_WriteString`).
    ///
    /// A zero byte inside `text` is written as it is, so the receiver sees the string end there.
    ///
    /// - Parameter text: The bytes of the text, without a terminator.
    public mutating func writeString(bytes text: some Sequence<UInt8>) {
        bytes.append(contentsOf: text)
        bytes.append(0)
    }

    /// Appends a coordinate the way `MSG_WriteCoord` does on Apple silicon, so every value can be written.
    ///
    /// The conversion of `value * 8` to an integer saturates and NaN becomes 0, then the result wraps to
    /// 16 bits. Use it where a C reference build's bytes must be matched exactly.
    ///
    /// - Parameter value: The coordinate in world units.
    public mutating func writeCoordinate(converting value: Float) {
        write(Int16(truncatingIfNeeded: Int32(saturating: value * 8)))
    }

    /// Appends an angle the way `MSG_WriteAngle` does, so every value can be written.
    ///
    /// The result is `((int)f * 256 / 360) & 255`, with the conversion saturating, NaN becoming 0 and the
    /// multiplication wrapping on overflow.
    ///
    /// - Parameter degrees: The angle in degrees.
    public mutating func writeAngle(converting degrees: Float) {
        write(UInt8(truncatingIfNeeded: (Int32(saturating: degrees) &* 256) / 360))
    }
}
