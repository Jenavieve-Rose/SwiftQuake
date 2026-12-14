// SPDX-License-Identifier: GPL-2.0-or-later

/// One decoded QuakeC value, typed by the definition it was read through.
///
/// Used where code works with definitions chosen at run time: the level spawner setting fields
/// by name, and the tools that print an entity. Each case matches one ``QuakeCType`` and holds the
/// Swift type that stands for it.
///
/// ```swift
/// let value = QuakeCValue.read(.vector, from: words, at: definition.offset)
/// if case .vector(let origin) = value { print(origin) }
/// ```
public enum QuakeCValue: Equatable, Sendable {
    /// No value, for a ``QuakeCType/void`` or ``QuakeCType/unknown`` definition.
    case void

    /// A string, as a handle to the string table.
    case string(StringReference)

    /// A float.
    case float(Float)

    /// A vector of three floats.
    case vector(SIMD3<Float>)

    /// An entity.
    case entity(EntityID)

    /// A reference to an entity field.
    case field(FieldReference)

    /// A function.
    case function(FunctionReference)

    /// An entity field pointer, as produced by the `address` instruction.
    case pointer(UInt32)

    /// Decodes the value of `type` that starts at word `offset` of `words`.
    ///
    /// - Parameters:
    ///   - type: The type to read the words as.
    ///   - words: The memory to read, such as the globals or one entity's fields.
    ///   - offset: The index of the value's first word. A vector uses this word and the next two.
    /// - Returns: The decoded value; ``void``, which also stands for an unknown type, reads no words.
    static func read(_ type: QuakeCType, from words: [UInt32], at offset: Int) -> QuakeCValue {
        switch type {
        case .void, .unknown: .void
        case .string: .string(.read(from: words, at: offset))
        case .float: .float(.read(from: words, at: offset))
        case .vector: .vector(.read(from: words, at: offset))
        case .entity: .entity(.read(from: words, at: offset))
        case .field: .field(.read(from: words, at: offset))
        case .function: .function(.read(from: words, at: offset))
        case .pointer: .pointer(words[offset])
        }
    }

    /// Writes the value's words into `words`, starting at word `offset`.
    ///
    /// - Parameters:
    ///   - words: The memory to write into, such as the globals or one entity's fields.
    ///   - offset: The index of the value's first word. A vector fills this word and the next two;
    ///     ``void`` writes nothing.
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
