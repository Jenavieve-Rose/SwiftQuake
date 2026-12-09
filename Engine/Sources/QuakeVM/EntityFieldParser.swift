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
            // Split on single spaces as the C loop does; a missing component reads as zero.
            let parts = String(text.prefix(Self.vectorTextCapacity)).split(
                separator: " ", omittingEmptySubsequences: false)
            let components = (0..<3).map { parts.indices.contains($0) ? Self.cFloat(String(parts[$0])) : 0 }
            return .vector(SIMD3(components[0], components[1], components[2]))
        case .entity:
            let number = QuakeNumber.leadingInteger(of: text)
            guard (0..<EntityStore.capacity).contains(number) else { throw .invalidEntity(number) }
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
