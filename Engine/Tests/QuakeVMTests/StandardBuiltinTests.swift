// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeFoundation
import QuakeVM
import Testing

/// A program with the fields and globals the entity builtins use, calling one builtin.
private struct BuiltinHarness {
    var machine: VirtualMachine
    let classname: EntityField<StringReference>
    let angles: EntityField<SIMD3<Float>>
    let idealYaw: EntityField<Float>
    let yawSpeed: EntityField<Float>
    private let callers: [Builtin: Int]

    init() throws {
        var builder = ProgramBuilder()
        for (name, type) in [
            ("classname", QuakeCType.string), ("angles", .vector), ("ideal_yaw", .float),
            ("yaw_speed", .float), ("origin", .vector), ("nextthink", .float), ("model", .string),
        ] {
            builder.field(name, type)
        }
        builder.global("self", .entity)
        builder.global("time", .float)
        for name in ["v_forward", "v_right", "v_up"] { builder.global(name, .vector) }
        var callers: [Builtin: Int] = [:]
        for builtin in Builtin.allCases where builtin.provider == .virtualMachine {
            let reference = builder.reference(toFunction: builder.builtin(builtin.quakeCName, number: builtin.rawValue))
            // `return` passes the builtin's result on; `done` would copy global 0 over it, as in C.
            callers[builtin] = builder.function("call_\(builtin)") { _ in
                [(.call3, reference, 0, 0), (.return, QuakeProgram.returnOffset, 0, 0)]
            }
        }
        let program = try builder.program()
        machine = VirtualMachine(program: program)
        classname = try program.field("classname")
        angles = try program.field("angles")
        idealYaw = try program.field("ideal_yaw")
        yawSpeed = try program.field("yaw_speed")
        self.callers = callers
    }

    /// Calls a builtin with arguments already placed in the parameter slots.
    mutating func call(_ builtin: Builtin) throws {
        var builtins = StandardBuiltins()
        try machine.execute(FunctionReference(index: callers[builtin] ?? 0), builtins: &builtins)
    }

    mutating func call<Value: ProgramValue>(_ builtin: Builtin, _ argument: Value) throws {
        machine.globals.setArgument(0, to: argument)
        try call(builtin)
    }

    func returned<Value: ProgramValue>(as type: Value.Type = Value.self) -> Value {
        machine.globals.returnValue(as: type)
    }

    func returnedText() throws -> String {
        try machine.strings.string(returned(as: StringReference.self))
    }
}

@Suite("Virtual machine builtins")
struct StandardBuiltinTests {
    @Test("ftos and vtos format as WinQuake's sprintf calls do")
    func textConversions() throws {
        var harness = try BuiltinHarness()
        try harness.call(.floatToString, Float(5))
        #expect(try harness.returnedText() == "5")
        try harness.call(.floatToString, Float(2.5))
        #expect(try harness.returnedText() == "  2.5")
        try harness.call(.floatToString, Float(-0.25))
        #expect(try harness.returnedText() == " -0.2")
        let first = harness.returned(as: StringReference.self)
        try harness.call(.vectorToString, SIMD3<Float>(1, 2.5, -3))
        #expect(try harness.returnedText() == "'  1.0   2.5  -3.0'")
        // Both share WinQuake's one temporary buffer.
        #expect(harness.returned(as: StringReference.self) == first)
    }

    @Test("Vector math")
    func vectorMath() throws {
        var harness = try BuiltinHarness()
        try harness.call(.vectorLength, SIMD3<Float>(3, 4, 0))
        #expect(harness.returned(as: Float.self) == 5)
        try harness.call(.normalize, SIMD3<Float>(3, 4, 0))
        #expect(harness.returned(as: SIMD3<Float>.self) == SIMD3(0.6, 0.8, 0))
        try harness.call(.normalize, SIMD3<Float>.zero)
        #expect(harness.returned(as: SIMD3<Float>.self) == .zero)
        for (vector, yaw) in [
            (SIMD3<Float>(0, 1, 0), Float(90)), (SIMD3(-1, 0, 0), 180), (SIMD3(0, -1, 0), 270), (.zero, 0),
        ] {
            try harness.call(.vectorToYaw, vector)
            #expect(harness.returned(as: Float.self) == yaw)
        }
        for (vector, angles) in [
            (SIMD3<Float>(0, 0, 1), SIMD3<Float>(90, 0, 0)), (SIMD3(0, 0, -1), SIMD3(270, 0, 0)),
            (SIMD3(1, 0, 1), SIMD3(45, 0, 0)), (SIMD3(1, 1, 0), SIMD3(0, 45, 0)), (SIMD3(1, 0, -1), SIMD3(315, 0, 0)),
        ] {
            try harness.call(.vectorToAngles, vector)
            #expect(harness.returned(as: SIMD3<Float>.self) == angles)
        }
    }

    @Test("makevectors sets the three direction globals")
    func makeVectors() throws {
        var harness = try BuiltinHarness()
        try harness.call(.makeVectors, SIMD3<Float>(0, 90, 0))
        let program = harness.machine.program
        let forward = harness.machine.globals[try program.global("v_forward", as: SIMD3<Float>.self)]
        let right = harness.machine.globals[try program.global("v_right", as: SIMD3<Float>.self)]
        let up = harness.machine.globals[try program.global("v_up", as: SIMD3<Float>.self)]
        #expect(abs(forward.x) < 1e-6 && forward.y == 1 && forward.z == 0)
        #expect(right.x == 1 && abs(right.y) < 1e-6 && right.z == 0)
        #expect(up == SIMD3(0, 0, 1))
    }

    @Test(
        "Rounding builtins",
        arguments: [
            (Builtin.roundToInteger, Float(2.5), Float(3)), (.roundToInteger, -2.5, -3), (.roundToInteger, 0.4, 0),
            (.floor, -1.5, -2), (.ceiling, 1.2, 2), (.absoluteValue, -3, 3),
        ])
    func rounding(builtin: Builtin, value: Float, expected: Float) throws {
        var harness = try BuiltinHarness()
        try harness.call(builtin, value)
        #expect(harness.returned(as: Float.self) == expected)
    }

    @Test("random follows the shared seeded generator")
    func random() throws {
        var harness = try BuiltinHarness()
        var reference = QuakeRandomGenerator()
        for _ in 0..<3 {
            try harness.call(.random)
            #expect(harness.returned(as: Float.self) == Float(reference.next()) / Float(QuakeRandomGenerator.maximum))
        }
        #expect(harness.machine.random == reference)
    }

    @Test("spawn, remove, find and nextent keep WinQuake's edict order")
    func entityBookkeeping() throws {
        var harness = try BuiltinHarness()
        try harness.call(.spawn)
        let first = harness.returned(as: EntityID.self)
        try harness.call(.spawn)
        let second = harness.returned(as: EntityID.self)
        #expect([first, second] == [EntityID(2), EntityID(3)])
        harness.machine.entities[second, harness.classname] = harness.machine.strings.allocate("monster_dog")

        harness.machine.globals.setArgument(0, to: EntityID.world)
        harness.machine.globals.setArgument(1, to: FieldReference(offset: harness.classname.offset))
        harness.machine.globals.setArgument(2, to: harness.machine.strings.allocate("monster_dog"))
        try harness.call(.find)
        #expect(harness.returned(as: EntityID.self) == second)

        try harness.call(.remove, first)
        #expect(harness.machine.entities.isFree(first))
        try harness.call(.nextEntity, EntityID(1))
        #expect(harness.returned(as: EntityID.self) == second)
        try harness.call(.nextEntity, second)
        #expect(harness.returned(as: EntityID.self) == .world)
        // Freed in the first two seconds, so it is reused at once.
        try harness.call(.spawn)
        #expect(harness.returned(as: EntityID.self) == first)
    }

    @Test("changeyaw turns by at most yaw_speed, the short way round")
    func changeYaw() throws {
        var harness = try BuiltinHarness()
        let entity = EntityID(1)
        harness.machine.globals[try harness.machine.program.global("self", as: EntityID.self)] = entity
        // Multiples of 45 degrees survive anglemod's 360/65536 steps exactly.
        for (current, ideal, speed, expected) in [
            (Float(0), Float(90), Float(45), Float(45)), (315, 45, 180, 45), (45, 315, 45, 0),
        ] {
            harness.machine.entities[entity, harness.angles] = SIMD3(0, current, 0)
            harness.machine.entities[entity, harness.idealYaw] = ideal
            harness.machine.entities[entity, harness.yawSpeed] = speed
            try harness.call(.changeYaw)
            #expect(harness.machine.entities[entity, harness.angles].y == expected)
        }
    }

    @Test("traceon and traceoff set the tracing flag")
    func tracing() throws {
        var harness = try BuiltinHarness()
        try harness.call(.traceOn)
        #expect(harness.machine.isTracing)
        try harness.call(.traceOff)
        #expect(!harness.machine.isTracing)
    }

    @Test("break stops the program")
    func breakpoint() throws {
        var harness = try BuiltinHarness()
        let error = #expect(throws: VirtualMachineError.self) { try harness.call(.breakpoint) }
        #expect(error?.fault == .programError("break statement"))
    }
}
