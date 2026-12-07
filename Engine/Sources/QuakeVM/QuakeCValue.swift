// SPDX-License-Identifier: GPL-2.0-or-later

/// One decoded QuakeC value, typed by the definition it was read through.
///
/// Used where code works with definitions chosen at run time: the level spawner setting fields
/// by name, and the tools that print an entity.
public enum QuakeCValue: Equatable, Sendable {
    case void
    case string(StringReference)
    case float(Float)
    case vector(SIMD3<Float>)
    case entity(EntityID)
    case field(FieldReference)
    case function(FunctionReference)
    /// An entity field pointer, as produced by the `address` instruction.
    case pointer(UInt32)

    static func read(_ type: QuakeCType, from words: [UInt32], at offset: Int) -> QuakeCValue {
        switch type {
        case .void: .void
        case .string: .string(.read(from: words, at: offset))
        case .float: .float(.read(from: words, at: offset))
        case .vector: .vector(.read(from: words, at: offset))
        case .entity: .entity(.read(from: words, at: offset))
        case .field: .field(.read(from: words, at: offset))
        case .function: .function(.read(from: words, at: offset))
        case .pointer: .pointer(words[offset])
        }
    }

    func write(to words: inout [UInt32], at offset: Int) {
        switch self {
        case .void: break
        case .string(let value): value.write(to: &words, at: offset)
        case .float(let value): value.write(to: &words, at: offset)
        case .vector(let value): value.write(to: &words, at: offset)
        case .entity(let value): value.write(to: &words, at: offset)
        case .field(let value): value.write(to: &words, at: offset)
        case .function(let value): value.write(to: &words, at: offset)
        case .pointer(let value): words[offset] = value
        }
    }

    /// The raw words, as WinQuake's diagnostic dumps print them.
    public var words: [UInt32] {
        var words = [UInt32](repeating: 0, count: 3)
        write(to: &words, at: 0)
        if case .vector = self { return words }
        return [words[0]]
    }
}
