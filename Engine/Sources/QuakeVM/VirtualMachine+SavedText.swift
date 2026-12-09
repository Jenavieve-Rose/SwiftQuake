// SPDX-License-Identifier: GPL-2.0-or-later
// The text form of entities and globals in a saved game follows id Software's WinQuake pr_edict.c
// (ED_Write, ED_WriteGlobals, PR_UglyValueString, ED_ParseGlobals, ED_ParseEdict).
import Foundation
import QuakeAssets

extension VirtualMachine {
    /// ED_WriteGlobals: the saved globals of type string, float or entity, as one `{ … }` block.
    public func savedGlobalsText() throws(VirtualMachineError.Fault) -> [UInt8] {
        var text = Array("{\n".utf8)
        for definition in program.globalDefinitions where definition.isSaved {
            guard [.string, .float, .entity].contains(definition.type) else { continue }
            text += try Self.pair(definition.name, uglyText(of: globals.value(of: definition)))
        }
        return text + Array("}\n".utf8)
    }

    /// ED_Write: every field of an edict that is not all zero, skipping the `_x`, `_y` and `_z` names that
    /// alias vector components. A free edict is an empty block.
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

    /// ED_ParseGlobals: sets each named global; unknown names are skipped with a console message.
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

    /// The edict part of Host_Loadgame_f: the edict is cleared, marked in use, then parsed as a map entity
    /// is (an empty block frees it).
    public mutating func loadEntity(_ block: BSPMap.Entity, into entity: EntityID) throws(VirtualMachineError.Fault) {
        entities.clear(entity)
        try EntityFieldParser(program: program).apply(block, to: entity, of: &self)
    }

    /// `sv.num_edicts` after a load: edicts are added zeroed, or dropped from the end.
    public mutating func setEntityCount(_ count: Int) throws(VirtualMachineError.Fault) {
        guard (entities.reservedCount...EntityStore.capacity).contains(count) else { throw .noFreeEntities }
        entities.setCount(count)
    }

    // PR_UglyValueString: floats as `%f`, entities as numbers, functions and fields by name.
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

    private static func pair(_ name: String, _ value: [UInt8]) -> [UInt8] {
        Array("\"\(name)\" \"".utf8) + value + Array("\"\n".utf8)
    }
}
