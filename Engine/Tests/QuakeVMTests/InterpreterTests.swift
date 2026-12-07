// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeVM
import Testing

/// Runs a scenario's entry function with only the virtual machine's own builtins.
func run(_ builder: ProgramBuilder, entry: Int) throws -> VirtualMachine {
    var machine = VirtualMachine(program: try builder.program())
    var builtins = StandardBuiltins()
    try machine.execute(FunctionReference(index: entry), builtins: &builtins)
    return machine
}

/// T3.1: a generated program exercising every opcode, parameter copying, local restoration
/// and recursion.
@Suite("Interpreter")
struct InterpreterTests {
    @Test("Each scenario leaves the expected words", arguments: OpcodeScenario.all)
    func scenario(_ scenario: OpcodeScenario) throws {
        let machine = try run(scenario.builder, entry: scenario.entry)
        let words = Array(machine.globals.words[scenario.result..<scenario.result + scenario.expected.count])
        #expect(words == scenario.expected)
    }

    @Test("The scenarios use all 66 opcodes")
    func coverage() throws {
        let used = try Set(OpcodeScenario.all.flatMap { try $0.builder.program().statements.map(\.opcode) })
        #expect(Opcode.allCases.count == 66)
        #expect(used == Set(Opcode.allCases))
    }

    @Test("Jumps test the raw word, so a float -0.0 is true")
    func negativeZeroIsTrue() throws {
        var builder = ProgramBuilder()
        let negativeZero = builder.constant(-0.0)
        let one = builder.constant(1)
        let result = builder.global(nil, .float)
        let entry = builder.function("main") { _ in
            [(.jumpIfFalse, negativeZero, 2, 0), (.storeFloat, one, result, 0), (.done, 0, 0, 0)]
        }
        let machine = try run(builder, entry: entry)
        #expect(machine.globals.words[result] == Float(1).bitPattern)
    }

    @Test("A builtin's caller resumes after it, with the call stack empty when done")
    func builtinCallResumes() throws {
        var builder = ProgramBuilder()
        let length = builder.reference(toFunction: builder.builtin("vlen", number: Builtin.vectorLength.rawValue))
        let vector = builder.constant(SIMD3<Float>(3, 4, 0))
        let result = builder.global(nil, .float)
        let entry = builder.function("main") { _ in
            [
                (.storeVector, vector, QuakeProgram.firstParameterOffset, 0), (.call1, length, 0, 0),
                (.storeFloat, QuakeProgram.returnOffset, result, 0), (.done, 0, 0, 0),
            ]
        }
        let machine = try run(builder, entry: entry)
        #expect(machine.globals.words[result] == Float(5).bitPattern)
        #expect(machine.currentFunction == nil)
    }
}
