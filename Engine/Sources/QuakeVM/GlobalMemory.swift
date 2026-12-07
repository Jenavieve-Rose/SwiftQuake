// SPDX-License-Identifier: GPL-2.0-or-later
// The return and parameter slots follow id Software's WinQuake pr_comp.h (OFS_RETURN, OFS_PARM0).

/// The program's global variables, including the return value and the eight parameter slots.
///
/// Statement operands are validated when the program loads, so the interpreter reads and writes
/// words here without checks of its own.
public struct GlobalMemory: Sendable {
    public internal(set) var words: [UInt32]

    init(_ words: [UInt32]) {
        self.words = words
    }

    public subscript<Value: ProgramValue>(variable: GlobalVariable<Value>) -> Value {
        get { Value.read(from: words, at: variable.offset) }
        set { newValue.write(to: &words, at: variable.offset) }
    }

    /// The value of a global chosen at run time, typed by its definition.
    public func value(of definition: GlobalDefinition) -> QuakeCValue {
        QuakeCValue.read(definition.type, from: words, at: definition.offset)
    }

    public mutating func setValue(_ value: QuakeCValue, of definition: GlobalDefinition) {
        value.write(to: &words, at: definition.offset)
    }

    subscript<Value: ProgramValue>(offset: Int, as type: Value.Type = Value.self) -> Value {
        get { Value.read(from: words, at: offset) }
        set { newValue.write(to: &words, at: offset) }
    }

    // MARK: Builtin arguments and results

    /// The value a caller placed in parameter slot `index` (0 through 7).
    public func argument<Value: ProgramValue>(_ index: Int, as type: Value.Type = Value.self) -> Value {
        self[Self.parameterOffset(index), as: type]
    }

    public mutating func setArgument<Value: ProgramValue>(_ index: Int, to value: Value) {
        self[Self.parameterOffset(index)] = value
    }

    /// Sets the return slot. A scalar result leaves the second and third words untouched, as in C.
    public mutating func setReturnValue<Value: ProgramValue>(_ value: Value) {
        self[QuakeProgram.returnOffset] = value
    }

    public func returnValue<Value: ProgramValue>(as type: Value.Type = Value.self) -> Value {
        self[QuakeProgram.returnOffset, as: type]
    }

    static func parameterOffset(_ index: Int) -> Int {
        QuakeProgram.firstParameterOffset + index * SIMD3<Float>.wordCount
    }
}
