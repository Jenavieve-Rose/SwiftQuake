// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake pr_edict.c (ED_ParseEdict, ED_ParseEpair, ED_NewString).
import Darwin
import QuakeAssets
import QuakeFoundation

/// Sets an edict's fields from one entity block of a map, with QuakeC's parsing rules.
///
/// The level spawner and the saved-game reader make one parser for the loaded program and call
/// ``apply(_:to:of:)`` for each entity block. The parser matches each key to a field the program defines and
/// decodes the value text as that field's type with ``parse(_:as:machine:)``. The text rules (vectors,
/// escapes and number reading) copy the C code, including its quirks, so that a level spawns the same
/// entities.
///
/// ```swift
/// try EntityFieldParser(program: program).apply(entity, to: id, of: &machine)
/// ```
struct EntityFieldParser {
    /// ED_ParseEpair copies vectors into a 128-byte buffer before splitting them.
    ///
    /// One byte is left for the terminator.
    private static let vectorTextCapacity = 127

    /// The program whose field and function definitions the keys and values are matched against.
    let program: QuakeProgram

    /// Sets an edict's fields from the keys and values of one entity block.
    ///
    /// This follows ED_ParseEdict. Keys are matched to field definitions by name; unknown keys and keys
    /// starting with `_` are ignored. A block with no keys leaves the edict free. A key of `angle` becomes
    /// `angles` with the value as the yaw, and `light` becomes `light_lev`, as in QuakeEd's maps.
    ///
    /// - Parameters:
    ///   - entity: The entity block, as the map's entity lump holds it.
    ///   - id: The edict to fill in.
    ///   - machine: The machine that owns the edicts and the string table.
    /// - Throws: A `VirtualMachineError.Fault` when a value can't be decoded: see ``parse(_:as:machine:)``.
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

    /// Returns the value that `text` spells, decoded as a field of type `type`.
    ///
    /// This follows ED_ParseEpair. Strings are copied into the machine's string table with their escapes
    /// resolved. A field value names another field, and a function value names a function, both by name.
    /// A `void`, pointer or unknown field reads as `void`.
    ///
    /// - Parameters:
    ///   - text: The value as written in the map or saved game.
    ///   - type: The type of the field the value is for.
    ///   - machine: The machine whose string table and globals the decoding uses.
    /// - Returns: The decoded value.
    /// - Throws: `invalidEntity` when an entity number is negative or not below the machine's
    ///   ``EntityStore/capacity`` (600 under the classic profile, 32,000 under the extended one), and
    ///   `programError` when a field or function name isn't in the program.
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
        case .void, .pointer, .unknown:
            return .void
        }
    }

    /// Returns the three numbers of a vector written as text, read through the shared 128-byte buffer.
    ///
    /// This is ED_ParseEpair's vector loop: `strcpy` into the buffer, then three times skip to the next space
    /// or terminator, end the number there and read it. A vector with fewer than three numbers steps past its
    /// own terminator into what the previous vector left in the buffer, as C does (`r1m4`'s `"mangle" "20"`).
    ///
    /// ```swift
    /// var buffer = [UInt8](repeating: 0, count: 128)
    /// let origin = EntityFieldParser.parseVector("32 -16 8", buffer: &buffer)  // SIMD3(32, -16, 8)
    /// ```
    ///
    /// - Parameters:
    ///   - text: The vector's text: up to 127 bytes are used.
    ///   - buffer: The 128-byte scratch buffer, which keeps the bytes of the previous vector.
    /// - Returns: The vector's `x`, `y` and `z`.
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

    /// Returns the number that `text` starts with, as the C library's `atof` reads it.
    ///
    /// The map and save parsers use `atof` (not Quake's own `Q_atof`). The text is read in the
    /// C locale whatever the process locale is, so a save written as `1.500000` never reads as 1.
    ///
    /// - Parameter text: The number as text, possibly followed by other characters.
    /// - Returns: The number, or 0 when the text doesn't start with one.
    private static func cFloat(_ text: String) -> Float {
        Float(CLocaleNumbers.double(text))
    }

    /// Returns the bytes of a string value with its escapes resolved.
    ///
    /// This follows ED_NewString: `\n` becomes a newline; a backslash before any other character becomes a
    /// backslash and swallows that character. A character above 255 becomes `?`, so every result is bytes.
    ///
    /// ```swift
    /// EntityFieldParser.unescaped("one\\ntwo")  // the bytes of "one", a newline, "two"
    /// ```
    ///
    /// - Parameter text: The string as written in the map.
    /// - Returns: The string's bytes, without a terminator.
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
