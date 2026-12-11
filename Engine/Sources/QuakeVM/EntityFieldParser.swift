// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake pr_edict.c (ED_ParseEdict, ED_ParseEpair, ED_NewString).
import Darwin
import QuakeAssets
import QuakeFoundation

/// Sets an edict's fields from one entity block of a map, with QuakeC's parsing rules.
struct EntityFieldParser {
    /// ED_ParseEpair copies vectors into a 128-byte buffer before splitting them.
    private static let vectorTextCapacity = 127

    let program: QuakeProgram

    /// ED_ParseEdict. Keys are matched to field definitions by name; unknown keys and keys
    /// starting with `_` are ignored. A block with no keys leaves the edict free.
    func apply(
        _ entity: BSPMap.Entity, to id: EntityID, of machine: inout VirtualMachine
    ) throws(VirtualMachineError.Fault) {
        for field in entity.fields {
            var key = field.key
            var value = field.value
            // QuakeEd writes a single yaw as `angle`; `light` is renamed to avoid a clash.
            if key == "angle" {
                key = "angles"
                value = "0 \(value) 0"
            } else if key == "light" {
                key = "light_lev"
            }
            while key.hasSuffix(" ") { key.removeLast() }
            guard !key.hasPrefix("_"), let definition = program.fieldDefinition(named: key) else { continue }
            machine.entities.setValue(try parse(value, as: definition.type, machine: &machine), of: definition, for: id)
        }
        if entity.fields.isEmpty {
            machine.entities.markFree(id, at: nil)
        }
    }

    /// ED_ParseEpair: decode a value as the field's type.
    func parse(
        _ text: String, as type: QuakeCType, machine: inout VirtualMachine
    ) throws(VirtualMachineError.Fault) -> QuakeCValue {
        switch type {
        case .string:
            return .string(machine.strings.allocate(bytes: Self.unescaped(text)))
        case .float:
            return .float(Self.cFloat(text))
        case .vector:
            return .vector(Self.parseVector(text, buffer: &machine.vectorParseBuffer))
        case .entity:
            let number = QuakeNumber.leadingInteger(of: text)
            guard (0..<machine.entities.capacity).contains(number) else { throw .invalidEntity(number) }
            return .entity(EntityID(number))
        case .field:
            guard let field = program.fieldDefinition(named: text) else {
                throw .programError("ED_ParseEdict: can't find field \(text)")
            }
            // WinQuake stores the global at the field's offset here, not the offset itself.
            return .field(machine.globals[field.offset, as: FieldReference.self])
        case .function:
            guard let function = program.function(named: text) else {
                throw .programError("ED_ParseEdict: can't find function \(text)")
            }
            return .function(function)
        case .void, .pointer:
            return .void
        }
    }

    /// ED_ParseEpair's vector loop: `strcpy` into the 128-byte buffer, then three times skip to the next space
    /// or terminator, end the number there and read it. A vector with fewer than three numbers steps past its
    /// own terminator into what the previous vector left in the buffer, as C does (`r1m4`'s `"mangle" "20"`).
    static func parseVector(_ text: String, buffer: inout [UInt8]) -> SIMD3<Float> {
        let bytes = Array(text.utf8.prefix(vectorTextCapacity))
        buffer.replaceSubrange(0..<bytes.count, with: bytes)
        buffer[bytes.count] = 0
        var components = SIMD3<Float>()
        var start = 0
        for index in 0..<3 {
            var end = start
            while end < buffer.count, buffer[end] != 0, buffer[end] != UInt8(ascii: " ") { end += 1 }
            if end < buffer.count { buffer[end] = 0 }
            let number = start < buffer.count ? buffer[start..<end] : []
            components[index] = cFloat(String(decoding: number, as: UTF8.self))
            start = end + 1
        }
        return components
    }

    /// The C library's `atof`, which the map and save parsers use (not Quake's own `Q_atof`), read in the
    /// C locale whatever the process locale is, so a save written as `1.500000` never reads as 1.
    private static func cFloat(_ text: String) -> Float {
        Float(CLocaleNumbers.double(text))
    }

    /// ED_NewString: `\n` becomes a newline; a backslash before any other character becomes a
    /// backslash and swallows that character.
    static func unescaped(_ text: String) -> [UInt8] {
        let bytes = Array(text.unicodeScalars.map { $0.value <= 0xff ? UInt8($0.value) : UInt8(ascii: "?") })
        var result: [UInt8] = []
        var index = 0
        while index < bytes.count {
            if bytes[index] == UInt8(ascii: "\\") && index + 1 < bytes.count {
                index += 1
                result.append(bytes[index] == UInt8(ascii: "n") ? UInt8(ascii: "\n") : UInt8(ascii: "\\"))
            } else {
                result.append(bytes[index])
            }
            index += 1
        }
        return result
    }
}
