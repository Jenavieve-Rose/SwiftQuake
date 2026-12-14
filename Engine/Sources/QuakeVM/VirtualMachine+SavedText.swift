// SPDX-License-Identifier: GPL-2.0-or-later
// The text form of entities and globals in a saved game follows id Software's WinQuake pr_edict.c
// (ED_Write, ED_WriteGlobals, PR_UglyValueString, ED_ParseGlobals, ED_ParseEdict).
import Foundation
import QuakeAssets

extension VirtualMachine {
    /// Returns the saved globals as the text of one `{ … }` block (`ED_WriteGlobals`).
    ///
    /// Only globals the compiler marked as saved, and only those of type string, float or entity, are
    /// written, each as a `"name" "value"` line in the program's definition order.
    ///
    /// ```swift
    /// var text = try machine.savedGlobalsText()
    /// for entity in machine.entities.ids { text += try machine.savedText(of: entity) }
    /// ```
    ///
    /// - Returns: The block as 8-bit Quake text, ready to append to a saved game.
    /// - Throws: ``VirtualMachineError/Fault/invalidString(_:)`` if a string global refers outside the
    ///   string table.
    public func savedGlobalsText() throws(VirtualMachineError.Fault) -> [UInt8] {
        var text = Array("{\n".utf8)
        for definition in program.globalDefinitions where definition.isSaved {
            guard [.string, .float, .entity].contains(definition.type) else { continue }
            text += try Self.pair(definition.name, uglyText(of: globals.value(of: definition)))
        }
        return text + Array("}\n".utf8)
    }

    /// Returns the text of one entity's block in a saved game (`ED_Write`).
    ///
    /// Every field that isn't all zero is written as a `"name" "value"` line, skipping the `_x`, `_y` and
    /// `_z` names that alias vector components. A free entity is written as an empty block.
    ///
    /// ```swift
    /// let block = try machine.savedText(of: entity)
    /// ```
    ///
    /// - Parameter entity: The entity to write.
    /// - Returns: The block as 8-bit Quake text.
    /// - Throws: ``VirtualMachineError/Fault/invalidString(_:)`` if a string field refers outside the
    ///   string table.
    public func savedText(of entity: EntityID) throws(VirtualMachineError.Fault) -> [UInt8] {
        guard !entities.isFree(entity) else { return Array("{\n}\n".utf8) }
        var text = Array("{\n".utf8)
        for definition in program.fieldDefinitions.dropFirst() {
            let name = Array(definition.name.utf8)
            if name.count >= 2, name[name.count - 2] == UInt8(ascii: "_") { continue }
            let value = entities.value(of: definition, for: entity)
            guard value.words.contains(where: { $0 != 0 }) else { continue }
            text += try Self.pair(definition.name, uglyText(of: value))
        }
        return text + Array("}\n".utf8)
    }

    /// Sets each global that a saved-game block names (`ED_ParseGlobals`).
    ///
    /// A name that isn't a global is skipped, and the function reports it in the returned text.
    ///
    /// ```swift
    /// let messages = try machine.loadGlobals(globalsBlock)
    /// ```
    ///
    /// - Parameter block: The parsed globals block of a saved game.
    /// - Returns: The console messages the load produced, one line for each unknown name; empty when
    ///   every name was a global.
    /// - Throws: The fault ``EntityFieldParser`` raises when a value doesn't parse as its global's type.
    public mutating func loadGlobals(_ block: BSPMap.Entity) throws(VirtualMachineError.Fault) -> String {
        var messages = ""
        for field in block.fields {
            guard let definition = program.globalDefinition(named: field.key) else {
                messages += "'\(field.key)' is not a global\n"
                continue
            }
            let parser = EntityFieldParser(program: program)
            globals.setValue(try parser.parse(field.value, as: definition.type, machine: &self), of: definition)
        }
        return messages
    }

    /// Loads one entity from a saved-game block (the edict part of `Host_Loadgame_f`).
    ///
    /// The entity is cleared, marked in use, then parsed as a map entity is; an empty block frees it.
    ///
    /// ```swift
    /// try machine.loadEntity(block, into: entity)
    /// ```
    ///
    /// - Parameters:
    ///   - block: The parsed entity block of a saved game.
    ///   - entity: The entity that receives the fields.
    /// - Throws: The fault ``EntityFieldParser`` raises, such as an invalid entity or a value that doesn't
    ///   parse as its field's type.
    public mutating func loadEntity(_ block: BSPMap.Entity, into entity: EntityID) throws(VirtualMachineError.Fault) {
        entities.clear(entity)
        try EntityFieldParser(program: program).apply(block, to: entity, of: &self)
    }

    /// Sets how many entities exist, as `sv.num_edicts` does after a load.
    ///
    /// Entities are added zeroed, or dropped from the end.
    ///
    /// ```swift
    /// try machine.setEntityCount(edicts.count)
    /// ```
    ///
    /// - Parameter count: The new number of entities, counting the world and the player slots. It must be
    ///   at least the number of reserved entities and at most the capacity of ``entities``, which the
    ///   machine's ``limits`` set: 600 under the classic profile and 32,000 under the extended one.
    /// - Throws: ``VirtualMachineError/Fault/noFreeEntities`` if `count` is outside that range.
    public mutating func setEntityCount(_ count: Int) throws(VirtualMachineError.Fault) {
        guard (entities.reservedCount...entities.capacity).contains(count) else { throw .noFreeEntities }
        entities.setCount(count)
    }

    /// Returns a value in the saved-game form of `PR_UglyValueString`.
    ///
    /// Floats are written with `%f`, entities as numbers, and functions and fields by name.
    ///
    /// - Parameter value: The value to write.
    /// - Returns: The value's text as 8-bit Quake text.
    /// - Throws: ``VirtualMachineError/Fault/invalidString(_:)`` if a string value refers outside the
    ///   string table.
    private func uglyText(of value: QuakeCValue) throws(VirtualMachineError.Fault) -> [UInt8] {
        switch value {
        case .string(let reference): Array(try strings.bytes(of: reference))
        case .entity(let entity): Array(String(entity.index).utf8)
        case .function(let function):
            Array(
                (program.functions.indices.contains(function.index) ? program.functions[function.index].name : "").utf8)
        case .field(let field):
            Array((program.fieldDefinitions.first { $0.offset == field.offset }?.name ?? "").utf8)
        case .void: Array("void".utf8)
        case .float(let number): Array(String(format: "%f", Double(number)).utf8)
        case .vector(let vector):
            Array(String(format: "%f %f %f", Double(vector.x), Double(vector.y), Double(vector.z)).utf8)
        case .pointer: Array("bad type \(QuakeCType.pointer.rawValue)".utf8)
        }
    }

    /// Returns one `"name" "value"` line of a saved-game block, ending in a newline.
    ///
    /// - Parameters:
    ///   - name: The global or field name.
    ///   - value: The value's text.
    /// - Returns: The line as bytes.
    private static func pair(_ name: String, _ value: [UInt8]) -> [UInt8] {
        Array("\"\(name)\" \"".utf8) + value + Array("\"\n".utf8)
    }
}
