// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeTestSupport
import QuakeVM

/// Writes small `progs.dat` files for tests, in the layout WinQuake's pr_comp.h describes.
///
/// Globals 0–27 are the reserved return and parameter slots. Statement 0 is a `done`, as the
/// QuakeC compiler emits, and function 0 is the null function.
struct ProgramBuilder {
    typealias Instruction = (opcode: Opcode, a: Int, b: Int, c: Int)

    private struct DefinitionRecord {
        let type: QuakeCType
        let offset: Int
        let name: Int
        let isSaved: Bool
    }

    private struct FunctionRecord {
        let firstStatement: Int
        let firstLocal: Int
        let localCount: Int
        let name: Int
        let parameterWidths: [Int]
    }

    var version: Int32 = 6
    var crc: Int32 = 5927
    private(set) var statements: [Instruction] = [(.done, 0, 0, 0)]
    private(set) var globals = [UInt32](repeating: 0, count: QuakeProgram.reservedGlobalCount)
    private var strings: [UInt8] = [0]
    private var globalDefinitions: [DefinitionRecord] = []
    private var fieldDefinitions: [DefinitionRecord] = []
    private var functions: [FunctionRecord] = [
        FunctionRecord(firstStatement: 0, firstLocal: 0, localCount: 0, name: 0, parameterWidths: [])
    ]
    private(set) var wordsPerEntity = 1

    /// The index the next declared function will get, for functions that call themselves.
    var nextFunctionIndex: Int { functions.count }

    // MARK: Definitions

    mutating func string(_ text: String) -> Int {
        let offset = strings.count
        strings.append(contentsOf: text.utf8)
        strings.append(0)
        return offset
    }

    /// Allocates a global and returns its offset. Named globals get a definition.
    @discardableResult
    mutating func global(
        _ name: String? = nil, _ type: QuakeCType, initial: [UInt32] = [], isSaved: Bool = false
    ) -> Int {
        let offset = globals.count
        globals.append(contentsOf: (0..<type.wordCount).map { initial.indices.contains($0) ? initial[$0] : 0 })
        if let name {
            globalDefinitions.append(DefinitionRecord(type: type, offset: offset, name: string(name), isSaved: isSaved))
        }
        return offset
    }

    mutating func constant(_ value: Float) -> Int { global(nil, .float, initial: [value.bitPattern]) }

    mutating func constant(_ value: SIMD3<Float>) -> Int {
        global(nil, .vector, initial: [value.x.bitPattern, value.y.bitPattern, value.z.bitPattern])
    }

    mutating func constant(string text: String) -> Int { global(nil, .string, initial: [UInt32(string(text))]) }

    /// Declares an entity field and returns the offset of a `.field` global holding it, as qcc does.
    @discardableResult
    mutating func field(_ name: String, _ type: QuakeCType) -> Int {
        let offset = wordsPerEntity
        wordsPerEntity += type.wordCount
        fieldDefinitions.append(DefinitionRecord(type: type, offset: offset, name: string(name), isSaved: false))
        return global(name, .field, initial: [UInt32(offset)])
    }

    /// Declares a builtin function and returns its function index.
    mutating func builtin(_ name: String, number: Int) -> Int {
        functions.append(
            FunctionRecord(
                firstStatement: -number, firstLocal: 0, localCount: 0, name: string(name), parameterWidths: []))
        return functions.count - 1
    }

    /// Declares a bytecode function. Its parameters and locals occupy `parameters.sum + extraLocals`
    /// fresh globals starting at `firstLocal`, which `body` receives to address them.
    @discardableResult
    mutating func function(
        _ name: String, parameters: [Int] = [], extraLocals: Int = 0, body: (_ firstLocal: Int) -> [Instruction]
    ) -> Int {
        let firstLocal = globals.count
        let localCount = parameters.reduce(0, +) + extraLocals
        globals.append(contentsOf: repeatElement(0, count: localCount))
        let instructions = body(firstLocal)
        functions.append(
            FunctionRecord(
                firstStatement: statements.count, firstLocal: firstLocal, localCount: localCount, name: string(name),
                parameterWidths: parameters))
        statements += instructions
        globalDefinitions.append(
            DefinitionRecord(
                type: .function, offset: global(nil, .function, initial: [UInt32(functions.count - 1)]),
                name: string(name), isSaved: false))
        return functions.count - 1
    }

    /// The offset of the `.function` global that names function `index`.
    mutating func reference(toFunction index: Int) -> Int {
        global(nil, .function, initial: [UInt32(index)])
    }

    // MARK: Encoding

    var data: Data {
        var file = ByteBuilder()
        let headerSize = 15 * 4
        var sections = ByteBuilder()
        var table: [(offset: Int, count: Int)] = []
        func section(count: Int, _ write: (inout ByteBuilder) -> Void) {
            table.append((headerSize + sections.count, count))
            write(&sections)
        }
        section(count: statements.count) { builder in
            for statement in statements {
                builder.append(statement.opcode.rawValue)
                for operand in [statement.a, statement.b, statement.c] {
                    builder.append(UInt16(truncatingIfNeeded: operand))
                }
            }
        }
        for definitions in [globalDefinitions, fieldDefinitions] {
            section(count: definitions.count) { builder in
                for definition in definitions {
                    builder.append(definition.type.rawValue | (definition.isSaved ? 0x8000 : 0))
                    builder.append(UInt16(definition.offset))
                    builder.append(Int32(definition.name))
                }
            }
        }
        section(count: functions.count) { builder in
            for function in functions {
                for value in [function.firstStatement, function.firstLocal, function.localCount, 0, function.name, 0] {
                    builder.append(Int32(value))
                }
                builder.append(Int32(function.parameterWidths.count))
                builder.append(
                    bytes: (0..<8).map {
                        UInt8(function.parameterWidths.indices.contains($0) ? function.parameterWidths[$0] : 0)
                    })
            }
        }
        section(count: strings.count) { $0.append(bytes: strings) }
        section(count: globals.count) { builder in
            for word in globals { builder.append(word) }
        }
        file.append(version)
        file.append(crc)
        for entry in table {
            file.append(Int32(entry.offset))
            file.append(Int32(entry.count))
        }
        file.append(Int32(wordsPerEntity))
        file.append(bytes: sections.bytes)
        return file.data
    }

    func program() throws -> QuakeProgram {
        try QuakeProgram(data: data, file: "test.dat")
    }
}
