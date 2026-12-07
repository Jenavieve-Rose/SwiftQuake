// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeVM
import Testing

/// Records every builtin it receives and the argument count of each call.
private struct RecordingBuiltins: BuiltinProvider {
    var calls: [(builtin: Builtin, argumentCount: Int)] = []

    mutating func call(_ builtin: Builtin, machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        calls.append((builtin, machine.argumentCount))
    }
}

/// A program declaring builtin slots 1 through 79 and a caller for each.
private struct SlotProgram {
    let program: QuakeProgram
    /// The function that calls slot `n` with three arguments, by slot.
    let callers: [Int: Int]

    init() throws {
        var builder = ProgramBuilder()
        var callers: [Int: Int] = [:]
        for slot in 1...Builtin.allCases.count {
            let reference = builder.reference(toFunction: builder.builtin("slot\(slot)", number: slot))
            callers[slot] = builder.function("call\(slot)") { _ in [(.call3, reference, 0, 0), (.done, 0, 0, 0)] }
        }
        program = try builder.program()
        self.callers = callers
    }
}

/// T3.3: dispatch for every builtin slot, 0 through 78.
@Suite("Builtin dispatch")
struct BuiltinDispatchTests {
    @Test("The enum names slots 0 through 78 with WinQuake's unassigned slots marked")
    func slotTable() {
        #expect(Builtin.allCases.map(\.rawValue) == Array(0...78))
        let unassigned = Builtin.allCases.filter { $0.provider == .none }.map(\.rawValue)
        #expect(unassigned == [0, 5, 33, 39, 42, 50, 60, 61, 62, 63, 64, 65, 66, 71])
        let world = Builtin.allCases.filter { $0.provider == .world }.map(\.rawValue)
        #expect(world == [16, 17, 32, 34, 40, 41, 44, 67])
        #expect(Builtin.precacheModel2.quakeCName == "precache_model")
        #expect(Builtin.vectorToAngles.quakeCName == "vectoangles")
    }

    @Test("Each assigned slot reaches the provider as its own case", arguments: 1...78)
    func dispatch(slot: Int) throws {
        let slots = try SlotProgram()
        var machine = VirtualMachine(program: slots.program)
        var builtins = RecordingBuiltins()
        let caller = FunctionReference(index: try #require(slots.callers[slot]))
        let builtin = try #require(Builtin(rawValue: slot))
        if builtin.provider == .none {
            let error = #expect(throws: VirtualMachineError.self) { try machine.execute(caller, builtins: &builtins) }
            #expect(error?.fault == .unassignedBuiltin(slot))
            #expect(error?.function == "call\(slot)")
            #expect(builtins.calls.isEmpty)
        } else {
            try machine.execute(caller, builtins: &builtins)
            #expect(builtins.calls.map(\.builtin) == [builtin])
            #expect(builtins.calls.map(\.argumentCount) == [3])
        }
    }

    @Test("A slot past the table is a bad builtin number")
    func slotPastTheTable() throws {
        let slots = try SlotProgram()
        var machine = VirtualMachine(program: slots.program)
        var builtins = RecordingBuiltins()
        let caller = FunctionReference(index: try #require(slots.callers[79]))
        let error = #expect(throws: VirtualMachineError.self) { try machine.execute(caller, builtins: &builtins) }
        #expect(error?.fault == .invalidBuiltin(79))
    }

    @Test("Without a server, world and server builtins are reported unavailable")
    func unavailableWithoutServer() throws {
        let slots = try SlotProgram()
        for builtin in [Builtin.traceLine, .setModel, .precacheSound] {
            var machine = VirtualMachine(program: slots.program)
            var builtins = StandardBuiltins()
            let caller = FunctionReference(index: try #require(slots.callers[builtin.rawValue]))
            let error = #expect(throws: VirtualMachineError.self) { try machine.execute(caller, builtins: &builtins) }
            #expect(error?.fault == .builtinUnavailable(builtin))
        }
    }
}
