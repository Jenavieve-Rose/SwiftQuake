// SPDX-License-Identifier: GPL-2.0-or-later
// Field reads map WinQuake's MSG_Read* (common.c) onto NetworkMessageReader.
import QuakeFoundation

extension ServerMessageParser {
    mutating func byte() throws(ProtocolViolation) -> Int {
        do { return Int(try reader.read(UInt8.self)) } catch { throw .truncated }
    }

    /// A signed byte, as `MSG_ReadChar`.
    mutating func char() throws(ProtocolViolation) -> Float {
        do { return Float(try reader.read(Int8.self)) } catch { throw .truncated }
    }

    mutating func short() throws(ProtocolViolation) -> Int {
        do { return Int(try reader.read(Int16.self)) } catch { throw .truncated }
    }

    mutating func unsignedShort() throws(ProtocolViolation) -> UInt16 {
        do { return try reader.read(UInt16.self) } catch { throw .truncated }
    }

    mutating func long() throws(ProtocolViolation) -> Int {
        do { return Int(try reader.read(Int32.self)) } catch { throw .truncated }
    }

    mutating func float() throws(ProtocolViolation) -> Float {
        do { return try reader.readFloat() } catch { throw .truncated }
    }

    mutating func coordinate() throws(ProtocolViolation) -> Float {
        do { return try reader.readCoordinate() } catch { throw .truncated }
    }

    mutating func angle() throws(ProtocolViolation) -> Float {
        do { return try reader.readAngle() } catch { throw .truncated }
    }

    mutating func string() throws(ProtocolViolation) -> String {
        do { return try reader.readString() } catch { throw .truncated }
    }

    mutating func position() throws(ProtocolViolation) -> SIMD3<Float> {
        SIMD3(try coordinate(), try coordinate(), try coordinate())
    }
}
