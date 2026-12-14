// SPDX-License-Identifier: GPL-2.0-or-later
// The return and parameter slots follow id Software's WinQuake pr_comp.h (OFS_RETURN, OFS_PARM0).

/// The program's global variables, including the return value and the eight parameter slots.
///
/// Statement operands are validated when the program loads, so the interpreter reads and writes
/// words here without checks of its own.
///
/// Memory is an array of 32-bit words. The return value starts at word 1 (`QuakeProgram.returnOffset`) and
/// the eight parameter slots follow from word 4, three words each, so a vector argument fits. The program's
/// own globals come after them. Typed access goes through a ``GlobalVariable`` resolved once by name, or
/// through a definition when the type is only known at run time. Builtins use ``argument(_:as:)`` and
/// ``setReturnValue(_:)``.
///
/// ```swift
/// let target = machine.globals.argument(0, as: EntityID.self)
/// machine.globals.setReturnValue(Float(1))
/// machine.globals[timeGlobal] = 12.5
/// ```
public struct GlobalMemory: Sendable {
    /// Every word of global memory, by offset.
    public internal(set) var words: [UInt32]

    /// Creates global memory holding `words`.
    ///
    /// - Parameter words: The program's initial global words.
    init(_ words: [UInt32]) {
        self.words = words
    }

    /// Accesses the value of a typed global variable.
    ///
    /// - Parameter variable: The variable, resolved by name beforehand.
    /// - Returns: The variable's value.
    public subscript<Value: ProgramValue>(variable: GlobalVariable<Value>) -> Value {
        get { Value.read(from: words, at: variable.offset) }
        set { newValue.write(to: &words, at: variable.offset) }
    }

    /// Returns the value of a global chosen at run time, typed by its definition.
    ///
    /// - Parameter definition: The global's definition, which gives its type and offset.
    /// - Returns: The global's value, read as the definition's type.
    public func value(of definition: GlobalDefinition) -> QuakeCValue {
        QuakeCValue.read(definition.type, from: words, at: definition.offset)
    }

    /// Stores a value in a global chosen at run time.
    ///
    /// - Parameters:
    ///   - value: The value to store; its type should match the definition's.
    ///   - definition: The global's definition, which gives its offset.
    public mutating func setValue(_ value: QuakeCValue, of definition: GlobalDefinition) {
        value.write(to: &words, at: definition.offset)
    }

    /// Accesses the value at a word offset.
    ///
    /// - Parameters:
    ///   - offset: The offset of the value's first word.
    ///   - type: The type to read or write the words as.
    /// - Returns: The value stored there.
    subscript<Value: ProgramValue>(offset: Int, as type: Value.Type = Value.self) -> Value {
        get { Value.read(from: words, at: offset) }
        set { newValue.write(to: &words, at: offset) }
    }

    // MARK: Builtin arguments and results

    /// Returns the value a caller placed in parameter slot `index` (0 through 7).
    ///
    /// - Parameters:
    ///   - index: The parameter slot, from 0.
    ///   - type: The type to read the slot as.
    /// - Returns: The slot's value.
    public func argument<Value: ProgramValue>(_ index: Int, as type: Value.Type = Value.self) -> Value {
        self[Self.parameterOffset(index), as: type]
    }

    /// Places a value in parameter slot `index`, as a caller does before a call.
    ///
    /// - Parameters:
    ///   - index: The parameter slot, from 0.
    ///   - value: The value to store.
    public mutating func setArgument<Value: ProgramValue>(_ index: Int, to value: Value) {
        self[Self.parameterOffset(index)] = value
    }

    /// Sets the return slot.
    ///
    /// A scalar result leaves the second and third words untouched, as in C.
    ///
    /// - Parameter value: The value a builtin or function returns.
    public mutating func setReturnValue<Value: ProgramValue>(_ value: Value) {
        self[QuakeProgram.returnOffset] = value
    }

    /// Returns the value in the return slot.
    ///
    /// - Parameter type: The type to read the slot as.
    /// - Returns: The slot's value.
    public func returnValue<Value: ProgramValue>(as type: Value.Type = Value.self) -> Value {
        self[QuakeProgram.returnOffset, as: type]
    }

    /// Returns the word offset of parameter slot `index`.
    ///
    /// - Parameter index: The parameter slot, from 0.
    /// - Returns: The offset: each slot is three words, starting at `QuakeProgram.firstParameterOffset`.
    static func parameterOffset(_ index: Int) -> Int {
        QuakeProgram.firstParameterOffset + index * SIMD3<Float>.wordCount
    }
}
