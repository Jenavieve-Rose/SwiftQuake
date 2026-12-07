// SPDX-License-Identifier: GPL-2.0-or-later
// Instruction semantics follow id Software's WinQuake pr_exec.c (the switch in PR_ExecuteProgram).

extension VirtualMachine {
    /// What the interpreter does after one statement.
    enum Continuation {
        case next
        case jump(to: Int)
        case call(function: Int)
        case `return`
    }

    private static let truth: Float = 1
    private static let falsehood: Float = 0
    /// `state` schedules the next think a tenth of a second ahead (WinQuake without `FPS_20`).
    private static let animationInterval = 0.1
}

extension VirtualMachine {
    mutating func perform(
        _ statement: QuakeProgram.Statement, builtins: inout some BuiltinProvider
    ) throws(VirtualMachineError.Fault) -> Continuation {
        let (a, b, c) = (statement.a, statement.b, statement.c)
        switch statement.opcode {
        case .done, .return:
            globals.words.replaceSubrange(
                QuakeProgram.returnOffset..<QuakeProgram.returnOffset + 3, with: globals.words[a..<a + 3])
            return .return
        case .multiplyFloats, .divideFloats, .addFloats, .subtractFloats, .dotProduct,
            .multiplyFloatByVector, .multiplyVectorByFloat, .addVectors, .subtractVectors:
            performArithmetic(statement.opcode, a, b, c)
        case .equalFloats, .equalVectors, .equalStrings, .equalEntities, .equalFunctions,
            .notEqualFloats, .notEqualVectors, .notEqualStrings, .notEqualEntities, .notEqualFunctions,
            .lessOrEqual, .greaterOrEqual, .less, .greater, .and, .or, .bitwiseAnd, .bitwiseOr:
            try performComparison(statement.opcode, a, b, c)
        case .notFloat, .notVector, .notString, .notEntity, .notFunction:
            try performNot(statement.opcode, a, c)
        case .loadFloat, .loadVector, .loadString, .loadEntity, .loadField, .loadFunction, .address:
            try performLoad(statement.opcode, a, b, c)
        case .storeFloat, .storeVector, .storeString, .storeEntity, .storeField, .storeFunction:
            let width = statement.opcode == .storeVector ? 3 : 1
            globals.words.replaceSubrange(b..<b + width, with: globals.words[a..<a + width])
        case .storeThroughPointerFloat, .storeThroughPointerVector, .storeThroughPointerString,
            .storeThroughPointerEntity, .storeThroughPointerField, .storeThroughPointerFunction:
            let width = statement.opcode == .storeThroughPointerVector ? 3 : 1
            let target = try entities.store(globals.words[a..<a + width], through: globals.words[b])
            builtins.didStore(statement.opcode, entity: target.entity, fieldOffset: target.fieldOffset, machine: self)
        case .jumpIfTrue, .jumpIfFalse:
            // The test is on the raw word, so a float -0.0 counts as true, as in C.
            let isTrue = globals.words[a] != 0
            return isTrue == (statement.opcode == .jumpIfTrue) ? .jump(to: b) : .next
        case .jump:
            return .jump(to: a)
        case .call0, .call1, .call2, .call3, .call4, .call5, .call6, .call7, .call8:
            return try performCall(globals[a, as: FunctionReference.self], statement.opcode, builtins: &builtins)
        case .state:
            try performState(frame: globals[a, as: Float.self], think: globals[b, as: FunctionReference.self])
        }
        return .next
    }

    private mutating func performArithmetic(_ opcode: Opcode, _ a: Int, _ b: Int, _ c: Int) {
        let operands = globals
        func float(_ offset: Int) -> Float { operands[offset, as: Float.self] }
        func vector(_ offset: Int) -> SIMD3<Float> { operands[offset, as: SIMD3<Float>.self] }
        switch opcode {
        case .multiplyFloats: globals[c] = float(a) * float(b)
        case .divideFloats: globals[c] = float(a) / float(b)
        case .addFloats: globals[c] = float(a) + float(b)
        case .subtractFloats: globals[c] = float(a) - float(b)
        case .dotProduct:
            let (left, right) = (vector(a), vector(b))
            // Summed left to right, as the C expression is, so rounding matches.
            globals[c] = left.x * right.x + left.y * right.y + left.z * right.z
        case .multiplyFloatByVector: globals[c] = float(a) * vector(b)
        case .multiplyVectorByFloat: globals[c] = vector(a) * float(b)
        case .addVectors: globals[c] = vector(a) + vector(b)
        default: globals[c] = vector(a) - vector(b)
        }
    }

    private mutating func performComparison(
        _ opcode: Opcode, _ a: Int, _ b: Int, _ c: Int
    ) throws(VirtualMachineError.Fault) {
        let operands = globals
        func float(_ offset: Int) -> Float { operands[offset, as: Float.self] }
        func vector(_ offset: Int) -> SIMD3<Float> { operands[offset, as: SIMD3<Float>.self] }
        let result: Float
        switch opcode {
        case .equalFloats: result = Self.boolean(float(a) == float(b))
        case .notEqualFloats: result = Self.boolean(float(a) != float(b))
        case .equalVectors: result = Self.boolean(vector(a) == vector(b))
        case .notEqualVectors: result = Self.boolean(vector(a) != vector(b))
        case .equalStrings:
            result = Self.boolean(try strings.compare(globals[a], globals[b]) == 0)
        case .notEqualStrings:
            // C stores `strcmp`'s value itself, not just whether it is nonzero.
            result = Float(try strings.compare(globals[a], globals[b]))
        case .equalEntities, .equalFunctions: result = Self.boolean(globals.words[a] == globals.words[b])
        case .notEqualEntities, .notEqualFunctions: result = Self.boolean(globals.words[a] != globals.words[b])
        case .lessOrEqual: result = Self.boolean(float(a) <= float(b))
        case .greaterOrEqual: result = Self.boolean(float(a) >= float(b))
        case .less: result = Self.boolean(float(a) < float(b))
        case .greater: result = Self.boolean(float(a) > float(b))
        case .and: result = Self.boolean(float(a) != 0 && float(b) != 0)
        case .or: result = Self.boolean(float(a) != 0 || float(b) != 0)
        case .bitwiseAnd: result = Float(float(a).truncatedToInt32 & float(b).truncatedToInt32)
        default: result = Float(float(a).truncatedToInt32 | float(b).truncatedToInt32)
        }
        globals[c] = result
    }

    private mutating func performNot(_ opcode: Opcode, _ a: Int, _ c: Int) throws(VirtualMachineError.Fault) {
        let isFalse: Bool
        switch opcode {
        case .notFloat: isFalse = globals[a, as: Float.self] == 0
        case .notVector: isFalse = globals[a, as: SIMD3<Float>.self] == .zero
        case .notString: isFalse = try strings.isEmpty(globals[a])
        case .notEntity: isFalse = globals[a, as: EntityID.self].isWorld
        default: isFalse = globals[a, as: FunctionReference.self].isNone
        }
        globals[c] = Self.boolean(isFalse)
    }

    private mutating func performLoad(_ opcode: Opcode, _ a: Int, _ b: Int, _ c: Int) throws(VirtualMachineError.Fault)
    {
        let entity = globals[a, as: EntityID.self]
        let fieldOffset = globals[b, as: FieldReference.self].offset
        if opcode == .address {
            if entity.isWorld && isLevelActive { throw .assignmentToWorld }
            globals.words[c] = try entities.pointer(to: entity, fieldOffset: fieldOffset)
            return
        }
        let width = opcode == .loadVector ? 3 : 1
        let loaded = try entities.loadWords(of: entity, fieldOffset: fieldOffset, count: width)
        globals.words.replaceSubrange(c..<c + width, with: loaded)
    }

    private mutating func performCall(
        _ callee: FunctionReference, _ opcode: Opcode, builtins: inout some BuiltinProvider
    ) throws(VirtualMachineError.Fault) -> Continuation {
        guard !callee.isNone else { throw .nullFunctionCall }
        guard let function = program.function(callee) else { throw .invalidFunction(callee.index) }
        switch function.body {
        case .builtin(let number):
            try callBuiltin(number: number, argumentCount: opcode.argumentCount ?? 0, builtins: &builtins)
            return .next
        case .bytecode:
            return .call(function: callee.index)
        }
    }

    /// The `state` instruction: `self.frame = a; self.think = b; self.nextthink = time + 0.1`.
    private mutating func performState(frame: Float, think: FunctionReference) throws(VirtualMachineError.Fault) {
        let entity = try entities.validated(globals[require(systemGlobals.selfEntity, "self")])
        let time = globals[try require(systemGlobals.time, "time")]
        // `time + 0.1` is a double sum in C, rounded once to float.
        entities[entity, try require(systemFields.nextThink, "nextthink")] = Float(
            Double(time) + Self.animationInterval)
        entities[entity, try require(systemFields.frame, "frame")] = frame
        entities[entity, try require(systemFields.think, "think")] = think
    }

    static func boolean(_ value: Bool) -> Float { value ? truth : falsehood }
}
