// SPDX-License-Identifier: GPL-2.0-or-later
// Opcode numbering follows id Software's WinQuake pr_comp.h; semantics follow pr_exec.c.

/// One QuakeC instruction, as stored in `progs.dat`.
///
/// A compiled QuakeC program is an array of statements, each an opcode and three 16-bit operands `a`,
/// `b` and `c`. The raw value is the opcode number the file stores, in the order of WinQuake's
/// `pr_comp.h`. Arithmetic and comparisons read operands `a` and `b` and write `c`; comparisons and
/// logic write 1 or 0 as a float. Stores copy `a` into `b`. Branches use `a` or `b` as a statement
/// offset relative to the branch itself. Which operands name globals, and how wide each is, is given
/// by ``operandUses``.
///
/// ```swift
/// let statement = program.statements[0]
/// if let count = statement.opcode.argumentCount { print("call with \(count) arguments") }
/// ```
public enum Opcode: UInt16, CaseIterable, Sendable {
    /// Returns from the function with the three words at `a` as the return value, as ``return`` does.
    case done

    /// Multiplies the floats at `a` and `b` into the float at `c`.
    case multiplyFloats

    /// Stores the dot product of the vectors at `a` and `b` in the float at `c`.
    case dotProduct

    /// Multiplies the float at `a` by the vector at `b` into the vector at `c`.
    case multiplyFloatByVector

    /// Multiplies the vector at `a` by the float at `b` into the vector at `c`.
    case multiplyVectorByFloat

    /// Divides the float at `a` by the float at `b` into the float at `c`.
    case divideFloats

    /// Adds the floats at `a` and `b` into the float at `c`.
    case addFloats

    /// Adds the vectors at `a` and `b` into the vector at `c`.
    case addVectors

    /// Subtracts the float at `b` from the float at `a` into the float at `c`.
    case subtractFloats

    /// Subtracts the vector at `b` from the vector at `a` into the vector at `c`.
    case subtractVectors

    /// Stores 1 in `c` if the floats at `a` and `b` are equal, otherwise 0.
    case equalFloats

    /// Stores 1 in `c` if every component of the vectors at `a` and `b` is equal, otherwise 0.
    case equalVectors

    /// Stores 1 in `c` if the strings at `a` and `b` have the same text, otherwise 0.
    case equalStrings

    /// Stores 1 in `c` if the entities at `a` and `b` are the same, otherwise 0.
    case equalEntities

    /// Stores 1 in `c` if the functions at `a` and `b` are the same, otherwise 0.
    case equalFunctions

    /// Stores 1 in `c` if the floats at `a` and `b` differ, otherwise 0.
    case notEqualFloats

    /// Stores 1 in `c` if any component of the vectors at `a` and `b` differs, otherwise 0.
    case notEqualVectors

    /// Stores the comparison of the strings at `a` and `b` in `c`: zero when the text is the same.
    ///
    /// As in WinQuake, the result is the value of `strcmp` itself, so it is non-zero but not
    /// necessarily 1 when the strings differ.
    case notEqualStrings

    /// Stores 1 in `c` if the entities at `a` and `b` differ, otherwise 0.
    case notEqualEntities

    /// Stores 1 in `c` if the functions at `a` and `b` differ, otherwise 0.
    case notEqualFunctions

    /// Stores 1 in `c` if the float at `a` is less than or equal to the float at `b`, otherwise 0.
    case lessOrEqual

    /// Stores 1 in `c` if the float at `a` is greater than or equal to the float at `b`, otherwise 0.
    case greaterOrEqual

    /// Stores 1 in `c` if the float at `a` is less than the float at `b`, otherwise 0.
    case less

    /// Stores 1 in `c` if the float at `a` is greater than the float at `b`, otherwise 0.
    case greater

    /// Loads the float field at field offset `b` of the entity at `a` into `c`.
    case loadFloat

    /// Loads the vector field at field offset `b` of the entity at `a` into the vector at `c`.
    case loadVector

    /// Loads the string field at field offset `b` of the entity at `a` into `c`.
    case loadString

    /// Loads the entity field at field offset `b` of the entity at `a` into `c`.
    case loadEntity

    /// Loads the field-reference field at field offset `b` of the entity at `a` into `c`.
    case loadField

    /// Loads the function field at field offset `b` of the entity at `a` into `c`.
    case loadFunction

    /// Stores in `c` a pointer to the field at field offset `b` of the entity at `a`.
    ///
    /// The `storeThroughPointer` instructions write through that pointer. WinQuake stops the program
    /// when the entity is the world while the server is running.
    case address

    /// Copies the float at `a` into the float at `b`.
    case storeFloat

    /// Copies the vector at `a` into the vector at `b`.
    case storeVector

    /// Copies the string at `a` into `b`.
    case storeString

    /// Copies the entity at `a` into `b`.
    case storeEntity

    /// Copies the field reference at `a` into `b`.
    case storeField

    /// Copies the function at `a` into `b`.
    case storeFunction

    /// Copies the float at `a` to the entity field that the pointer at `b` addresses.
    case storeThroughPointerFloat

    /// Copies the vector at `a` to the entity field that the pointer at `b` addresses.
    case storeThroughPointerVector

    /// Copies the string at `a` to the entity field that the pointer at `b` addresses.
    case storeThroughPointerString

    /// Copies the entity at `a` to the entity field that the pointer at `b` addresses.
    case storeThroughPointerEntity

    /// Copies the field reference at `a` to the entity field that the pointer at `b` addresses.
    case storeThroughPointerField

    /// Copies the function at `a` to the entity field that the pointer at `b` addresses.
    case storeThroughPointerFunction

    /// Returns from the function with the three words at `a` as the return value.
    ///
    /// The words are copied into the return global even when the value is a single float.
    case `return`

    /// Stores 1 in `c` if the float at `a` is zero, otherwise 0.
    case notFloat

    /// Stores 1 in `c` if every component of the vector at `a` is zero, otherwise 0.
    case notVector

    /// Stores 1 in `c` if the string at `a` is the empty string, otherwise 0.
    case notString

    /// Stores 1 in `c` if the entity at `a` is the world, otherwise 0.
    case notEntity

    /// Stores 1 in `c` if the function at `a` is the null function, otherwise 0.
    case notFunction

    /// Jumps by the offset in `b` if the value at `a` is non-zero.
    case jumpIfTrue

    /// Jumps by the offset in `b` if the value at `a` is zero.
    case jumpIfFalse

    /// Calls the function at `a`, with no arguments in the parameter globals.
    case call0

    /// Calls the function at `a`, with one argument in the parameter globals.
    case call1

    /// Calls the function at `a`, with two arguments in the parameter globals.
    case call2

    /// Calls the function at `a`, with three arguments in the parameter globals.
    case call3

    /// Calls the function at `a`, with four arguments in the parameter globals.
    case call4

    /// Calls the function at `a`, with five arguments in the parameter globals.
    case call5

    /// Calls the function at `a`, with six arguments in the parameter globals.
    case call6

    /// Calls the function at `a`, with seven arguments in the parameter globals.
    case call7

    /// Calls the function at `a`, with eight arguments in the parameter globals.
    case call8

    /// Sets `self`'s `frame` to the float at `a` and its `think` to the function at `b`.
    ///
    /// It also sets `self`'s `nextthink` to `time` plus 0.1 seconds, as WinQuake's `OP_STATE` does.
    case state

    /// Jumps by the offset in `a`.
    case jump

    /// Stores 1 in `c` if both floats at `a` and `b` are non-zero, otherwise 0.
    case and

    /// Stores 1 in `c` if either float at `a` or `b` is non-zero, otherwise 0.
    case or

    /// Stores in `c` the bitwise AND of the floats at `a` and `b`, each first truncated to an integer.
    case bitwiseAnd

    /// Stores in `c` the bitwise OR of the floats at `a` and `b`, each first truncated to an integer.
    case bitwiseOr

    /// How an instruction uses one of its three operands.
    ///
    /// ``Opcode/operandUses`` gives one of these for each of `a`, `b` and `c`.
    enum OperandUse: Equatable {
        /// The operand isn't used; its value is ignored.
        case unused

        /// A global variable that is read or written, `width` words long.
        case global(width: Int)

        /// A signed offset from this statement to the next one to run.
        case jumpOffset
    }

    /// The use of operands `a`, `b` and `c`, so a program can be validated before it runs.
    ///
    /// Decoding checks every ``OperandUse/global(width:)`` operand against the number of globals and
    /// every ``OperandUse/jumpOffset`` operand against the number of statements, then stores a jump's
    /// absolute target.
    var operandUses: (a: OperandUse, b: OperandUse, c: OperandUse) {
        let scalar = OperandUse.global(width: 1)
        let vector = OperandUse.global(width: 3)
        switch self {
        case .done, .return:
            return (vector, .unused, .unused)
        case .multiplyFloats, .divideFloats, .addFloats, .subtractFloats,
            .equalFloats, .equalStrings, .equalEntities, .equalFunctions,
            .notEqualFloats, .notEqualStrings, .notEqualEntities, .notEqualFunctions,
            .lessOrEqual, .greaterOrEqual, .less, .greater, .and, .or, .bitwiseAnd, .bitwiseOr:
            return (scalar, scalar, scalar)
        case .dotProduct, .equalVectors, .notEqualVectors:
            return (vector, vector, scalar)
        case .multiplyFloatByVector:
            return (scalar, vector, vector)
        case .multiplyVectorByFloat:
            return (vector, scalar, vector)
        case .addVectors, .subtractVectors:
            return (vector, vector, vector)
        case .loadFloat, .loadString, .loadEntity, .loadField, .loadFunction, .address:
            return (scalar, scalar, scalar)
        case .loadVector:
            return (scalar, scalar, vector)
        case .storeFloat, .storeString, .storeEntity, .storeField, .storeFunction:
            return (scalar, scalar, .unused)
        case .storeVector:
            return (vector, vector, .unused)
        case .storeThroughPointerVector:
            return (vector, scalar, .unused)
        case .storeThroughPointerFloat, .storeThroughPointerString, .storeThroughPointerEntity,
            .storeThroughPointerField, .storeThroughPointerFunction:
            return (scalar, scalar, .unused)
        case .notFloat, .notString, .notEntity, .notFunction:
            return (scalar, .unused, scalar)
        case .notVector:
            return (vector, .unused, scalar)
        case .jumpIfTrue, .jumpIfFalse:
            return (scalar, .jumpOffset, .unused)
        case .call0, .call1, .call2, .call3, .call4, .call5, .call6, .call7, .call8:
            return (scalar, .unused, .unused)
        case .state:
            return (scalar, scalar, .unused)
        case .jump:
            return (.jumpOffset, .unused, .unused)
        }
    }

    /// For the `call` instructions, how many arguments the caller placed in the parameter globals.
    ///
    /// The value is `nil` for every other opcode.
    var argumentCount: Int? {
        guard rawValue >= Self.call0.rawValue, rawValue <= Self.call8.rawValue else { return nil }
        return Int(rawValue - Self.call0.rawValue)
    }
}
