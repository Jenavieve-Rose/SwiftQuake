// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeVM
import Testing

/// A generated program that runs one entry function and leaves known words in one global.
struct OpcodeScenario: Sendable, CustomTestStringConvertible {
    let name: String
    let builder: ProgramBuilder
    let entry: Int
    let result: Int
    let expected: [UInt32]

    var testDescription: String { name }

    static func float(_ value: Float) -> [UInt32] { [value.bitPattern] }
    static func vector(_ x: Float, _ y: Float, _ z: Float) -> [UInt32] { [x, y, z].map(\.bitPattern) }

    /// `c = a <op> b` for constants of the given types.
    static func binary(
        _ opcode: Opcode, _ a: [UInt32], _ aType: QuakeCType, _ b: [UInt32], _ bType: QuakeCType,
        result resultType: QuakeCType, expected: [UInt32], label: String = ""
    ) -> OpcodeScenario {
        var builder = ProgramBuilder()
        let left = builder.global(nil, aType, initial: a)
        let right = builder.global(nil, bType, initial: b)
        let result = builder.global(nil, resultType)
        let entry = builder.function("main") { _ in [(opcode, left, right, result), (.done, 0, 0, 0)] }
        return OpcodeScenario(
            name: "\(opcode)\(label)", builder: builder, entry: entry, result: result, expected: expected)
    }

    static let all: [OpcodeScenario] =
        floatScenarios + vectorScenarios + referenceScenarios + notScenarios + storeScenarios + fieldScenarios
        + controlScenarios + callScenarios

    static let floatScenarios: [OpcodeScenario] = {
        let six = float(6)
        let four = float(4)
        let cases: [(Opcode, Float)] = [
            (.multiplyFloats, 24), (.divideFloats, 1.5), (.addFloats, 10), (.subtractFloats, 2),
            (.equalFloats, 0), (.notEqualFloats, 1), (.lessOrEqual, 0), (.greaterOrEqual, 1), (.less, 0),
            (.greater, 1), (.and, 1), (.or, 1), (.bitwiseAnd, 4), (.bitwiseOr, 6),
        ]
        return cases.map { binary($0.0, six, .float, four, .float, result: .float, expected: float($0.1)) }
            + [binary(.and, six, .float, float(0), .float, result: .float, expected: float(0), label: " with zero")]
    }()

    static let vectorScenarios: [OpcodeScenario] = {
        let a = vector(1, 2, 3)
        let b = vector(4, 5, 6)
        return [
            binary(.dotProduct, a, .vector, b, .vector, result: .float, expected: float(32)),
            binary(.multiplyFloatByVector, float(2), .float, b, .vector, result: .vector, expected: vector(8, 10, 12)),
            binary(.multiplyVectorByFloat, a, .vector, float(2), .float, result: .vector, expected: vector(2, 4, 6)),
            binary(.addVectors, a, .vector, b, .vector, result: .vector, expected: vector(5, 7, 9)),
            binary(.subtractVectors, a, .vector, b, .vector, result: .vector, expected: vector(-3, -3, -3)),
            binary(.equalVectors, a, .vector, a, .vector, result: .float, expected: float(1)),
            binary(.notEqualVectors, a, .vector, b, .vector, result: .float, expected: float(1)),
        ]
    }()

    static let referenceScenarios: [OpcodeScenario] = {
        func strings(_ opcode: Opcode, _ left: String, _ right: String, _ expected: Float) -> OpcodeScenario {
            var builder = ProgramBuilder()
            let a = builder.constant(string: left)
            let b = builder.constant(string: right)
            let result = builder.global(nil, .float)
            let entry = builder.function("main") { _ in [(opcode, a, b, result), (.done, 0, 0, 0)] }
            return OpcodeScenario(
                name: "\(opcode) \(left) \(right)", builder: builder, entry: entry, result: result,
                expected: float(expected))
        }
        return [
            strings(.equalStrings, "abc", "abc", 1),
            strings(.equalStrings, "abc", "abd", 0),
            // C stores strcmp's own value: 'c' - 'd'.
            strings(.notEqualStrings, "abc", "abd", -1),
            binary(.equalEntities, [1], .entity, [1], .entity, result: .float, expected: float(1)),
            binary(.notEqualEntities, [1], .entity, [2], .entity, result: .float, expected: float(1)),
            binary(.equalFunctions, [3], .function, [3], .function, result: .float, expected: float(1)),
            binary(.notEqualFunctions, [3], .function, [3], .function, result: .float, expected: float(0)),
        ]
    }()

    static let notScenarios: [OpcodeScenario] = {
        func not(_ opcode: Opcode, _ value: [UInt32], _ type: QuakeCType, _ expected: Float) -> OpcodeScenario {
            var builder = ProgramBuilder()
            let operand = builder.global(nil, type, initial: value)
            let result = builder.global(nil, .float)
            let entry = builder.function("main") { _ in [(opcode, operand, 0, result), (.done, 0, 0, 0)] }
            return OpcodeScenario(
                name: "\(opcode) \(value)", builder: builder, entry: entry, result: result, expected: float(expected))
        }
        return [
            not(.notFloat, float(0), .float, 1), not(.notFloat, float(2), .float, 0),
            not(.notVector, vector(0, 0, 0), .vector, 1), not(.notVector, vector(0, 0, 1), .vector, 0),
            not(.notString, [0], .string, 1),
            not(.notEntity, [0], .entity, 1), not(.notEntity, [1], .entity, 0),
            not(.notFunction, [0], .function, 1), not(.notFunction, [5], .function, 0),
        ]
    }()

    static let storeScenarios: [OpcodeScenario] = {
        let cases: [(Opcode, QuakeCType, [UInt32])] = [
            (.storeFloat, .float, float(7)), (.storeVector, .vector, vector(1, 2, 3)), (.storeString, .string, [1]),
            (.storeEntity, .entity, [1]), (.storeField, .field, [2]), (.storeFunction, .function, [1]),
        ]
        return cases.map { opcode, type, value in
            var builder = ProgramBuilder()
            let source = builder.global(nil, type, initial: value)
            let result = builder.global(nil, type)
            let entry = builder.function("main") { _ in [(opcode, source, result, 0), (.done, 0, 0, 0)] }
            return OpcodeScenario(name: "\(opcode)", builder: builder, entry: entry, result: result, expected: value)
        }
    }()
}
