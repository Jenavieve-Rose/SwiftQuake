// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeVM
import Testing

/// Runs `main` and returns the error it must throw.
private func fault(
    in builder: ProgramBuilder, entry: Int, prepare: (inout VirtualMachine) -> Void = { _ in },
    sourceLocation: SourceLocation = #_sourceLocation
) throws -> VirtualMachineError? {
    var machine = VirtualMachine(program: try builder.program())
    prepare(&machine)
    var builtins = StandardBuiltins()
    return #expect(throws: VirtualMachineError.self, sourceLocation: sourceLocation) {
        try machine.execute(FunctionReference(index: entry), builtins: &builtins)
    }
}

/// T3.2: bad pointers, runaway loops and the other run-time faults each throw a
/// `VirtualMachineError` naming the function and statement.
@Suite("Interpreter faults")
struct InterpreterFaultTests {
    @Test("A loop that never ends stops after the statement budget")
    func runawayLoop() throws {
        var builder = ProgramBuilder()
        let entry = builder.function("spin") { _ in [(.jump, 0, 0, 0)] }
        let error = try #require(try fault(in: builder, entry: entry))
        #expect(error.fault == .runawayLoop(limit: VirtualMachine.statementBudget))
        #expect(error.function == "spin")
        #expect(error.statement == 1)
        #expect(error.description.contains("spin"))
    }

    @Test(
        "Stores through a bad pointer are rejected",
        arguments: [UInt32(0), 1_000_000, 195])
    func badPointer(_ pointer: UInt32) throws {
        var builder = ProgramBuilder()
        builder.field("health", .float)
        let value = builder.constant(1)
        let target = builder.global(nil, .pointer, initial: [pointer])
        let entry = builder.function("poke") { _ in
            [(.storeFloat, value, value, 0), (.storeThroughPointerFloat, value, target, 0)]
        }
        let error = try #require(try fault(in: builder, entry: entry))
        #expect(error.fault == .invalidPointer(pointer))
        #expect(error.function == "poke")
        #expect(error.statement == 2)
    }

    @Test("Loads from a missing entity or field are rejected")
    func badEntityAndField() throws {
        var builder = ProgramBuilder()
        builder.field("health", .float)
        let missingEntity = builder.global(nil, .entity, initial: [50])
        let player = builder.global(nil, .entity, initial: [1])
        let badField = builder.global(nil, .field, initial: [200])
        let goodField = builder.global(nil, .field, initial: [1])
        let result = builder.global(nil, .float)
        let first = builder.function("missingEntity") { _ in [(.loadFloat, missingEntity, goodField, result)] }
        let second = builder.function("missingField") { _ in [(.loadFloat, player, badField, result)] }
        #expect(try fault(in: builder, entry: first)?.fault == .invalidEntity(50))
        #expect(try fault(in: builder, entry: second)?.fault == .invalidField(200))
    }

    @Test("Taking a world field's address fails once the level is active")
    func assignmentToWorld() throws {
        var builder = ProgramBuilder()
        let field = builder.field("health", .float)
        let world = builder.global(nil, .entity, initial: [0])
        let pointer = builder.global(nil, .pointer)
        let entry = builder.function("touchWorld") { _ in [(.address, world, field, pointer), (.done, 0, 0, 0)] }
        _ = try run(builder, entry: entry)
        let error = try fault(in: builder, entry: entry) { $0.isLevelActive = true }
        #expect(error?.fault == .assignmentToWorld)
        #expect(error?.function == "touchWorld")
    }

    @Test("Calling the null function is a fault")
    func nullFunction() throws {
        var builder = ProgramBuilder()
        let none = builder.reference(toFunction: 0)
        let entry = builder.function("caller") { _ in [(.call0, none, 0, 0)] }
        let error = try fault(in: builder, entry: entry)
        #expect(error?.fault == .nullFunctionCall)
        #expect(error?.function == "caller")
    }

    /// `main` plus `depth(n)` through `depth(0)` is n + 2 frames; with the engine's call, 31 fit.
    @Test("Recursion deeper than the call stack overflows", arguments: [(29, true), (30, false)])
    func callStackDepth(depth: Int, fits: Bool) throws {
        var builder = ProgramBuilder()
        let (zero, one, start) = (builder.constant(0), builder.constant(1), builder.constant(Float(depth)))
        let reference = builder.reference(toFunction: builder.nextFunctionIndex)
        let parameter = QuakeProgram.firstParameterOffset
        builder.function("depth", parameters: [1], extraLocals: 1) { local in
            [
                (.lessOrEqual, local, zero, local + 1), (.jumpIfFalse, local + 1, 2, 0), (.return, 0, 0, 0),
                (.subtractFloats, local, one, parameter), (.call1, reference, 0, 0), (.return, 0, 0, 0),
            ]
        }
        let entry = builder.function("main") { _ in
            [(.storeFloat, start, parameter, 0), (.call1, reference, 0, 0), (.done, 0, 0, 0)]
        }
        if fits {
            _ = try run(builder, entry: entry)
        } else {
            let error = try fault(in: builder, entry: entry)
            #expect(error?.fault == .callStackOverflow(limit: VirtualMachine.maximumCallDepth))
            #expect(error?.function == "depth")
        }
    }

    @Test("Saved locals beyond the local stack overflow")
    func localStackOverflow() throws {
        var builder = ProgramBuilder()
        let reference = builder.reference(toFunction: builder.nextFunctionIndex)
        let entry = builder.function("large", extraLocals: 1500) { _ in [(.call0, reference, 0, 0), (.done, 0, 0, 0)] }
        let error = try fault(in: builder, entry: entry)
        #expect(error?.fault == .localStackOverflow(limit: VirtualMachine.localStackCapacity))
        #expect(error?.function == "large")
        #expect(error?.statement == 1)
    }

    @Test("QuakeC's error builtin ends the run with its message")
    func errorBuiltin() throws {
        var builder = ProgramBuilder()
        let error = builder.reference(toFunction: builder.builtin("error", number: Builtin.error.rawValue))
        let message = builder.constant(string: "monster in a wall")
        let entry = builder.function("checkSpawn") { _ in
            [(.storeString, message, QuakeProgram.firstParameterOffset, 0), (.call1, error, 0, 0)]
        }
        let thrown = try fault(in: builder, entry: entry)
        #expect(thrown?.fault == .programError("monster in a wall"))
        #expect(thrown?.function == "checkSpawn")
        #expect(thrown?.statement == 2)
    }

    @Test("After a fault the machine runs again from a clean stack")
    func recoversAfterFault() throws {
        var builder = ProgramBuilder()
        let spin = builder.function("spin") { _ in [(.jump, 0, 0, 0)] }
        let fine = builder.function("fine") { _ in [(.done, 0, 0, 0)] }
        var machine = VirtualMachine(program: try builder.program())
        var builtins = StandardBuiltins()
        #expect(throws: VirtualMachineError.self) {
            try machine.execute(FunctionReference(index: spin), builtins: &builtins)
        }
        try machine.execute(FunctionReference(index: fine), builtins: &builtins)
        #expect(machine.currentFunction == nil)
    }
}
