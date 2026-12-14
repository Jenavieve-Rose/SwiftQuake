// SPDX-License-Identifier: GPL-2.0-or-later
// Instruction semantics follow id Software's WinQuake pr_exec.c (the switch in PR_ExecuteProgram).

extension VirtualMachine {
    /// What the interpreter does after one statement.
    ///
    /// ``perform(_:builtins:)`` returns one of these for each statement it runs, and
    /// ``execute(_:builtins:)`` turns it into the next statement index or a change of call frame.
    enum Continuation {
        /// Go on to the statement after this one.
        case next

        /// Continue at the statement with index `to`.
        case jump(to: Int)

        /// Enter the bytecode function with this index in the function table, then resume after this
        /// statement when it returns.
        case call(function: Int)

        /// Leave the current function.
        case `return`
    }

    /// The value the comparison and logic instructions store for true.
    private static let truth: Float = 1

    /// The value the comparison and logic instructions store for false.
    private static let falsehood: Float = 0

    /// `state` schedules the next think a tenth of a second ahead (WinQuake without `FPS_20`).
    private static let animationInterval = 0.1
}

extension VirtualMachine {
    /// Runs one QuakeC statement and says where to go next.
    ///
    /// The statement's `a`, `b` and `c` operands are word offsets into ``globals`` (or, for jumps, statement
    /// offsets). Each opcode follows the matching case of the switch in WinQuake's `PR_ExecuteProgram`.
    /// Calls to builtins run here, through `builtins`; calls to bytecode functions are returned as
    /// ``Continuation/call(function:)`` for the caller to enter.
    ///
    /// ```swift
    /// switch try perform(program.statements[statement], builtins: &builtins) {
    /// case .next: statement += 1
    /// case .jump(let target): statement = target
    /// default: break
    /// }
    /// ```
    ///
    /// - Parameters:
    ///   - statement: The statement to run.
    ///   - builtins: The provider that runs builtin functions the statement calls.
    /// - Returns: What the interpreter does next.
    /// - Throws: The fault the statement raises: for example a bad entity or field, the world entity being
    ///   assigned to, a null or invalid function, or a fault from a builtin.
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

    /// Runs a float or vector arithmetic instruction, storing the result at `c`.
    ///
    /// Any opcode other than the eight listed in ``perform(_:builtins:)`` is treated as a vector
    /// subtraction.
    ///
    /// - Parameters:
    ///   - opcode: The arithmetic opcode.
    ///   - a: The word offset of the left operand.
    ///   - b: The word offset of the right operand.
    ///   - c: The word offset where the result goes.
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

    /// Runs a comparison, logical or bitwise instruction, storing the result at `c`.
    ///
    /// Comparisons store 1 for true and 0 for false, except `notEqualStrings`, which stores `strcmp`'s
    /// value as C does. Bitwise and and or work on the operands truncated to 32-bit integers.
    ///
    /// - Parameters:
    ///   - opcode: The comparison opcode; any opcode not listed in ``perform(_:builtins:)`` is a bitwise or.
    ///   - a: The word offset of the left operand.
    ///   - b: The word offset of the right operand.
    ///   - c: The word offset where the result goes.
    /// - Throws: ``VirtualMachineError/Fault/invalidString(_:)`` when a string operand isn't in the string
    ///   table.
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

    /// Runs a logical not, storing 1 at `c` when the operand at `a` is zero, empty or null, and 0 otherwise.
    ///
    /// The test depends on the opcode: a float is zero, a vector is all zero, a string is empty, an entity
    /// is the world and a function is the null function.
    ///
    /// - Parameters:
    ///   - opcode: The not opcode; any opcode other than the first four is a function test.
    ///   - a: The word offset of the operand.
    ///   - c: The word offset where the result goes.
    /// - Throws: ``VirtualMachineError/Fault/invalidString(_:)`` when a string operand isn't in the string
    ///   table.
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

    /// Runs a field load, or an `address` instruction that stores a pointer to a field.
    ///
    /// `a` holds the entity and `b` the field reference. A load copies one word (three for a vector) of the
    /// field to `c`; `address` stores a pointer to the field at `c` instead.
    ///
    /// - Parameters:
    ///   - opcode: A load opcode or `address`.
    ///   - a: The word offset of the entity operand.
    ///   - b: The word offset of the field operand.
    ///   - c: The word offset where the loaded value or pointer goes.
    /// - Throws: ``VirtualMachineError/Fault/assignmentToWorld`` for `address` on the world entity once
    ///   the level is active, or the fault for an invalid entity or field.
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

    /// Runs a `call0` to `call8` instruction.
    ///
    /// A builtin runs at once through `builtins`; a bytecode function is left for the caller to enter.
    ///
    /// - Parameters:
    ///   - callee: The function to call.
    ///   - opcode: The call opcode, which gives the number of arguments.
    ///   - builtins: The provider that runs a builtin callee.
    /// - Returns: ``Continuation/next`` after a builtin, or ``Continuation/call(function:)`` for a bytecode
    ///   function.
    /// - Throws: ``VirtualMachineError/Fault/nullFunctionCall`` if `callee` is null,
    ///   ``VirtualMachineError/Fault/invalidFunction(_:)`` if it isn't in the program, or a fault from the
    ///   builtin.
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

    /// Runs the `state` instruction: `self.frame = a; self.think = b; self.nextthink = time + 0.1`.
    ///
    /// - Parameters:
    ///   - frame: The animation frame to set on `self`.
    ///   - think: The function to run at the next think.
    /// - Throws: ``VirtualMachineError/Fault/missingDefinition(_:)`` if the program lacks `self`, `time`,
    ///   `nextthink`, `frame` or `think`, or the fault for an invalid `self` entity.
    private mutating func performState(frame: Float, think: FunctionReference) throws(VirtualMachineError.Fault) {
        let entity = try entities.validated(globals[require(systemGlobals.selfEntity, "self")])
        let time = globals[try require(systemGlobals.time, "time")]
        // `time + 0.1` is a double sum in C, rounded once to float.
        entities[entity, try require(systemFields.nextThink, "nextthink")] = Float(
            Double(time) + Self.animationInterval)
        entities[entity, try require(systemFields.frame, "frame")] = frame
        entities[entity, try require(systemFields.think, "think")] = think
    }

    /// Returns the float QuakeC uses for a Boolean: 1 for `true`, 0 for `false`.
    ///
    /// - Parameter value: The Boolean to convert.
    /// - Returns: 1 if `value` is `true`; otherwise, 0.
    static func boolean(_ value: Bool) -> Float { value ? truth : falsehood }
}
