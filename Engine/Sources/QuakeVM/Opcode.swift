// SPDX-License-Identifier: GPL-2.0-or-later
// Opcode numbering follows id Software's WinQuake pr_comp.h; semantics follow pr_exec.c.

/// One QuakeC instruction. The raw value is the opcode number stored in `progs.dat`.
///
/// Arithmetic and comparisons read operands `a` and `b` and write `c`. Stores copy `a` into
/// `b`. Branches use `a` or `b` as a statement offset relative to the branch itself.
public enum Opcode: UInt16, CaseIterable, Sendable {
    case done
    case multiplyFloats, dotProduct, multiplyFloatByVector, multiplyVectorByFloat
    case divideFloats
    case addFloats, addVectors
    case subtractFloats, subtractVectors
    case equalFloats, equalVectors, equalStrings, equalEntities, equalFunctions
    case notEqualFloats, notEqualVectors, notEqualStrings, notEqualEntities, notEqualFunctions
    case lessOrEqual, greaterOrEqual, less, greater
    case loadFloat, loadVector, loadString, loadEntity, loadField, loadFunction
    case address
    case storeFloat, storeVector, storeString, storeEntity, storeField, storeFunction
    case storeThroughPointerFloat, storeThroughPointerVector, storeThroughPointerString
    case storeThroughPointerEntity, storeThroughPointerField, storeThroughPointerFunction
    case `return`
    case notFloat, notVector, notString, notEntity, notFunction
    case jumpIfTrue, jumpIfFalse
    case call0, call1, call2, call3, call4, call5, call6, call7, call8
    case state
    case jump
    case and, or
    case bitwiseAnd, bitwiseOr

    /// How an instruction uses one of its three operands.
    enum OperandUse: Equatable {
        case unused
        /// A global variable that is read or written, `width` words long.
        case global(width: Int)
        /// A signed offset from this statement to the next one to run.
        case jumpOffset
    }

    /// The use of operands `a`, `b` and `c`, so a program can be validated before it runs.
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
    var argumentCount: Int? {
        guard rawValue >= Self.call0.rawValue, rawValue <= Self.call8.rawValue else { return nil }
        return Int(rawValue - Self.call0.rawValue)
    }
}
