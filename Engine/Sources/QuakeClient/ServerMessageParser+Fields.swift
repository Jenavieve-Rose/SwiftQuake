// SPDX-License-Identifier: GPL-2.0-or-later
// Field reads map WinQuake's MSG_Read* (common.c) onto NetworkMessageReader.
import QuakeFoundation

extension ServerMessageParser {
    /// Reads an unsigned byte, as `MSG_ReadByte`.
    ///
    /// - Returns: The byte's value, from 0 to 255.
    /// - Throws: ``ProtocolViolation`` when no bytes remain.
    mutating func byte() throws(ProtocolViolation) -> Int {
        do { return Int(try reader.read(UInt8.self)) } catch { throw .truncated }
    }

    /// Reads a signed byte, as `MSG_ReadChar`.
    ///
    /// - Returns: The byte's value, from -128 to 127.
    /// - Throws: ``ProtocolViolation`` when no bytes remain.
    mutating func char() throws(ProtocolViolation) -> Float {
        do { return Float(try reader.read(Int8.self)) } catch { throw .truncated }
    }

    /// Reads a signed 16-bit integer, as `MSG_ReadShort`.
    ///
    /// - Returns: The value.
    /// - Throws: ``ProtocolViolation`` when fewer than two bytes remain.
    mutating func short() throws(ProtocolViolation) -> Int {
        do { return Int(try reader.read(Int16.self)) } catch { throw .truncated }
    }

    /// Reads an unsigned 16-bit integer.
    ///
    /// - Returns: The value.
    /// - Throws: ``ProtocolViolation`` when fewer than two bytes remain.
    mutating func unsignedShort() throws(ProtocolViolation) -> UInt16 {
        do { return try reader.read(UInt16.self) } catch { throw .truncated }
    }

    /// Reads a signed 32-bit integer, as `MSG_ReadLong`.
    ///
    /// - Returns: The value.
    /// - Throws: ``ProtocolViolation`` when fewer than four bytes remain.
    mutating func long() throws(ProtocolViolation) -> Int {
        do { return Int(try reader.read(Int32.self)) } catch { throw .truncated }
    }

    /// Reads a 32-bit floating-point number, as `MSG_ReadFloat`.
    ///
    /// - Returns: The value.
    /// - Throws: ``ProtocolViolation`` when fewer than four bytes remain.
    mutating func float() throws(ProtocolViolation) -> Float {
        do { return try reader.readFloat() } catch { throw .truncated }
    }

    /// Reads a position along one axis, as `MSG_ReadCoord`.
    ///
    /// - Returns: The position in world units; the wire holds a signed 16-bit count of eighths.
    /// - Throws: ``ProtocolViolation`` when fewer than two bytes remain.
    mutating func coordinate() throws(ProtocolViolation) -> Float {
        do { return try reader.readCoordinate() } catch { throw .truncated }
    }

    /// Reads an angle, as `MSG_ReadAngle`.
    ///
    /// - Returns: The angle in degrees; the wire holds a signed byte in 256ths of a turn.
    /// - Throws: ``ProtocolViolation`` when no bytes remain.
    mutating func angle() throws(ProtocolViolation) -> Float {
        do { return try reader.readAngle() } catch { throw .truncated }
    }

    /// Reads a zero-terminated string, as `MSG_ReadString`.
    ///
    /// - Returns: The text, without its terminator.
    /// - Throws: ``ProtocolViolation`` when the bytes run out before the terminator.
    mutating func string() throws(ProtocolViolation) -> String {
        do { return try reader.readString() } catch { throw .truncated }
    }

    /// Reads a position in three dimensions: three coordinates in x, y, z order.
    ///
    /// - Returns: The position in world units.
    /// - Throws: ``ProtocolViolation`` when fewer than six bytes remain.
    mutating func position() throws(ProtocolViolation) -> SIMD3<Float> {
        SIMD3(try coordinate(), try coordinate(), try coordinate())
    }
}
