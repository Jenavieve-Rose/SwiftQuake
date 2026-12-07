// SPDX-License-Identifier: GPL-2.0-or-later

/// A Swift type that QuakeC values can be read as and written from.
///
/// QuakeC memory is an array of 32-bit words. Floats and vectors are stored as IEEE bit
/// patterns; entities, fields, strings and functions as unsigned integers.
public protocol ProgramValue: Sendable {
    static var wordCount: Int { get }
    /// Whether a QuakeC definition of `type` may be read as this Swift type.
    static func canRepresent(_ type: QuakeCType) -> Bool
    static func read(from words: [UInt32], at offset: Int) -> Self
    func write(to words: inout [UInt32], at offset: Int)
}

/// A value stored in one word that is a plain unsigned number.
protocol SingleWordValue: ProgramValue {
    init(word: UInt32)
    var word: UInt32 { get }
}

extension SingleWordValue {
    public static var wordCount: Int { 1 }
    public static func read(from words: [UInt32], at offset: Int) -> Self { Self(word: words[offset]) }
    public func write(to words: inout [UInt32], at offset: Int) { words[offset] = word }
}

extension Float: ProgramValue {
    public static var wordCount: Int { 1 }
    public static func canRepresent(_ type: QuakeCType) -> Bool { type == .float }
    public static func read(from words: [UInt32], at offset: Int) -> Float { Float(bitPattern: words[offset]) }
    public func write(to words: inout [UInt32], at offset: Int) { words[offset] = bitPattern }
}

extension SIMD3: ProgramValue where Scalar == Float {
    public static var wordCount: Int { 3 }
    public static func canRepresent(_ type: QuakeCType) -> Bool { type == .vector }

    public static func read(from words: [UInt32], at offset: Int) -> SIMD3<Float> {
        SIMD3(
            Float(bitPattern: words[offset]),
            Float(bitPattern: words[offset + 1]),
            Float(bitPattern: words[offset + 2]))
    }

    public func write(to words: inout [UInt32], at offset: Int) {
        words[offset] = x.bitPattern
        words[offset + 1] = y.bitPattern
        words[offset + 2] = z.bitPattern
    }
}

/// A handle to text in the VM's string table. The zero handle is the empty string.
public struct StringReference: Hashable, Sendable, SingleWordValue {
    public static let empty = StringReference(offset: 0)
    /// The byte offset of the text in the string table.
    public let offset: Int

    public init(offset: Int) { self.offset = offset }
    init(word: UInt32) { offset = Int(word) }
    var word: UInt32 { UInt32(truncatingIfNeeded: offset) }

    public static func canRepresent(_ type: QuakeCType) -> Bool { type == .string }
}

/// An index into the program's function table. Index zero means "no function".
public struct FunctionReference: Hashable, Sendable, SingleWordValue {
    public static let none = FunctionReference(index: 0)
    public let index: Int

    public init(index: Int) { self.index = index }
    init(word: UInt32) { index = Int(word) }
    var word: UInt32 { UInt32(truncatingIfNeeded: index) }

    public var isNone: Bool { index == 0 }
    public static func canRepresent(_ type: QuakeCType) -> Bool { type == .function }
}

/// A QuakeC `.field` value: which word of every entity a field occupies.
public struct FieldReference: Hashable, Sendable, SingleWordValue {
    public let offset: Int

    public init(offset: Int) { self.offset = offset }
    init(word: UInt32) { offset = Int(word) }
    var word: UInt32 { UInt32(truncatingIfNeeded: offset) }

    public static func canRepresent(_ type: QuakeCType) -> Bool { type == .field }
}

/// A typed global variable, resolved by name once so code can use it without lookups.
public struct GlobalVariable<Value: ProgramValue>: Hashable, Sendable {
    public let offset: Int
    public init(offset: Int) { self.offset = offset }
}

/// A typed entity field, resolved by name once so code can use it without lookups.
public struct EntityField<Value: ProgramValue>: Hashable, Sendable {
    public let offset: Int
    public init(offset: Int) { self.offset = offset }
}

extension Float {
    /// Converts the way a C `(int)` cast does on Apple silicon: toward zero, saturating at the
    /// `Int32` limits, with NaN becoming zero. Swift's own conversion traps instead.
    public var truncatedToInt32: Int32 {
        guard !isNaN else { return 0 }
        if self >= 2_147_483_648 { return .max }
        if self <= -2_147_483_648 { return .min }
        return Int32(rounded(.towardZero))
    }
}

extension Double {
    /// The C `(int)` cast of a double on Apple silicon; see `Float.truncatedToInt32`.
    var truncatedToInt32: Int32 {
        guard !isNaN else { return 0 }
        if self >= 2_147_483_648 { return .max }
        if self <= -2_147_483_648 { return .min }
        return Int32(rounded(.towardZero))
    }
}
