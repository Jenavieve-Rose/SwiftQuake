// SPDX-License-Identifier: GPL-2.0-or-later

/// A Swift type that QuakeC values can be read as and written from.
///
/// QuakeC memory is an array of 32-bit words. Floats and vectors are stored as IEEE bit
/// patterns; entities, fields, strings and functions as unsigned integers.
///
/// `Float`, `SIMD3<Float>`, ``EntityID``, ``StringReference``, ``FunctionReference`` and
/// ``FieldReference`` conform. ``GlobalVariable`` and ``EntityField`` use the conformance to read and
/// write one typed value without the caller handling words.
///
/// ```swift
/// var words = [UInt32](repeating: 0, count: 3)
/// SIMD3<Float>(1, 2, 3).write(to: &words, at: 0)
/// let origin = SIMD3<Float>.read(from: words, at: 0)  // (1, 2, 3)
/// ```
public protocol ProgramValue: Sendable {
    /// The number of 32-bit words a value occupies in QuakeC memory.
    static var wordCount: Int { get }

    /// Returns `true` if a QuakeC definition of `type` may be read as this Swift type; otherwise, `false`.
    ///
    /// - Parameter type: The type recorded in the definition.
    /// - Returns: Whether this Swift type can stand for `type`.
    static func canRepresent(_ type: QuakeCType) -> Bool

    /// Reads a value from `wordCount` words of `words`.
    ///
    /// - Parameters:
    ///   - words: The memory to read, such as the globals or one entity's fields.
    ///   - offset: The index of the value's first word.
    /// - Returns: The value stored there.
    static func read(from words: [UInt32], at offset: Int) -> Self

    /// Stores the value in `wordCount` words of `words`.
    ///
    /// - Parameters:
    ///   - words: The memory to write into.
    ///   - offset: The index of the value's first word.
    func write(to words: inout [UInt32], at offset: Int)
}

/// A type that is stored in one word as a plain unsigned number.
///
/// Conforming types supply the conversion to and from the word, and get ``ProgramValue/wordCount``,
/// ``ProgramValue/read(from:at:)`` and ``ProgramValue/write(to:at:)`` from the extension below. Entity,
/// string, function and field references conform.
protocol SingleWordValue: ProgramValue {
    /// Creates a value from the word stored in QuakeC memory.
    ///
    /// - Parameter word: The stored word.
    init(word: UInt32)

    /// The word to store in QuakeC memory.
    var word: UInt32 { get }
}

extension SingleWordValue {
    /// One word, for every single-word type.
    public static var wordCount: Int { 1 }

    /// Reads the value from the word at `offset`.
    ///
    /// - Parameters:
    ///   - words: The memory to read.
    ///   - offset: The index of the word.
    /// - Returns: The value that word holds.
    public static func read(from words: [UInt32], at offset: Int) -> Self { Self(word: words[offset]) }

    /// Stores the value's word at `offset`.
    ///
    /// - Parameters:
    ///   - words: The memory to write into.
    ///   - offset: The index of the word.
    public func write(to words: inout [UInt32], at offset: Int) { words[offset] = word }
}

extension Float: ProgramValue {
    /// One word: the float's IEEE bit pattern.
    public static var wordCount: Int { 1 }

    /// Returns `true` if `type` is ``QuakeCType/float``; otherwise, `false`.
    ///
    /// - Parameter type: The type recorded in the definition.
    /// - Returns: Whether a definition of `type` can be read as a `Float`.
    public static func canRepresent(_ type: QuakeCType) -> Bool { type == .float }

    /// Reads the float whose bit pattern is the word at `offset`.
    ///
    /// - Parameters:
    ///   - words: The memory to read.
    ///   - offset: The index of the word.
    /// - Returns: The float with that bit pattern.
    public static func read(from words: [UInt32], at offset: Int) -> Float { Float(bitPattern: words[offset]) }

    /// Stores the float's bit pattern at `offset`.
    ///
    /// - Parameters:
    ///   - words: The memory to write into.
    ///   - offset: The index of the word.
    public func write(to words: inout [UInt32], at offset: Int) { words[offset] = bitPattern }
}

extension SIMD3: ProgramValue where Scalar == Float {
    /// Three words: the bit patterns of x, y and z in that order.
    public static var wordCount: Int { 3 }

    /// Returns `true` if `type` is ``QuakeCType/vector``; otherwise, `false`.
    ///
    /// - Parameter type: The type recorded in the definition.
    /// - Returns: Whether a definition of `type` can be read as a `SIMD3<Float>`.
    public static func canRepresent(_ type: QuakeCType) -> Bool { type == .vector }

    /// Reads the vector from the three words that start at `offset`.
    ///
    /// - Parameters:
    ///   - words: The memory to read.
    ///   - offset: The index of the x component's word.
    /// - Returns: The vector, with x from `offset`, y from the next word and z from the one after.
    public static func read(from words: [UInt32], at offset: Int) -> SIMD3<Float> {
        SIMD3(
            Float(bitPattern: words[offset]),
            Float(bitPattern: words[offset + 1]),
            Float(bitPattern: words[offset + 2]))
    }

    /// Stores x, y and z in the three words that start at `offset`.
    ///
    /// - Parameters:
    ///   - words: The memory to write into.
    ///   - offset: The index of the x component's word.
    public func write(to words: inout [UInt32], at offset: Int) {
        words[offset] = x.bitPattern
        words[offset + 1] = y.bitPattern
        words[offset + 2] = z.bitPattern
    }
}

/// A handle to text in the VM's string table.
///
/// The zero handle is the empty string.
///
/// QuakeC stores a string as the byte offset of its first character in the ``StringTable``, where every
/// string ends in a NUL. The program's own strings keep the offsets `progs.dat` gives them, and strings
/// the engine builds while the game runs are appended after them.
///
/// ```swift
/// let name = StringReference(offset: 0)  // the same as StringReference.empty
/// ```
public struct StringReference: Hashable, Sendable, SingleWordValue {
    /// The handle of the empty string, at offset zero.
    public static let empty = StringReference(offset: 0)
    /// The byte offset of the text in the string table.
    public let offset: Int

    /// Creates a handle for the text at `offset` in the string table.
    ///
    /// - Parameter offset: The byte offset of the text's first character.
    public init(offset: Int) { self.offset = offset }

    /// Creates a handle from the word QuakeC stores.
    ///
    /// - Parameter word: The stored word, which is the byte offset.
    init(word: UInt32) { offset = Int(word) }

    /// The word QuakeC stores for the handle.
    var word: UInt32 { UInt32(truncatingIfNeeded: offset) }

    /// Returns `true` if `type` is ``QuakeCType/string``; otherwise, `false`.
    ///
    /// - Parameter type: The type recorded in the definition.
    /// - Returns: Whether a definition of `type` can be read as a ``StringReference``.
    public static func canRepresent(_ type: QuakeCType) -> Bool { type == .string }
}

/// An index into the program's function table.
///
/// Index zero means "no function".
///
/// A function-typed global or field holds one of these, and the `call` instructions take one as their
/// first operand. ``QuakeProgram/function(named:)`` finds the reference for a function by name.
///
/// ```swift
/// if let think = program.function(named: "StartFrame"), !think.isNone { print(think.index) }
/// ```
public struct FunctionReference: Hashable, Sendable, SingleWordValue {
    /// The null function, at index zero.
    public static let none = FunctionReference(index: 0)

    /// The position of the function in the program's function table.
    public let index: Int

    /// Creates a reference to the function at `index`.
    ///
    /// - Parameter index: The position in the function table; zero is the null function.
    public init(index: Int) { self.index = index }

    /// Creates a reference from the word QuakeC stores.
    ///
    /// - Parameter word: The stored word, which is the index.
    init(word: UInt32) { index = Int(word) }

    /// The word QuakeC stores for the reference.
    var word: UInt32 { UInt32(truncatingIfNeeded: index) }

    /// A Boolean value that indicates whether this is the null function.
    public var isNone: Bool { index == 0 }

    /// Returns `true` if `type` is ``QuakeCType/function``; otherwise, `false`.
    ///
    /// - Parameter type: The type recorded in the definition.
    /// - Returns: Whether a definition of `type` can be read as a ``FunctionReference``.
    public static func canRepresent(_ type: QuakeCType) -> Bool { type == .function }
}

/// A QuakeC `.field` value: which word of every entity a field occupies.
///
/// The `load` instructions take one as their second operand to say which field of an entity to read.
///
/// ```swift
/// let field = FieldReference(offset: definition.offset)
/// ```
public struct FieldReference: Hashable, Sendable, SingleWordValue {
    /// The index of the field's first word within an entity's words.
    public let offset: Int

    /// Creates a reference to the field at `offset`.
    ///
    /// - Parameter offset: The word offset within an entity.
    public init(offset: Int) { self.offset = offset }

    /// Creates a reference from the word QuakeC stores.
    ///
    /// - Parameter word: The stored word, which is the offset.
    init(word: UInt32) { offset = Int(word) }

    /// The word QuakeC stores for the reference.
    var word: UInt32 { UInt32(truncatingIfNeeded: offset) }

    /// Returns `true` if `type` is ``QuakeCType/field``; otherwise, `false`.
    ///
    /// - Parameter type: The type recorded in the definition.
    /// - Returns: Whether a definition of `type` can be read as a ``FieldReference``.
    public static func canRepresent(_ type: QuakeCType) -> Bool { type == .field }
}

/// A typed global variable, resolved by name once so code can use it without lookups.
///
/// The generic parameter is the Swift type the global is read and written as. The server resolves its
/// system globals (`time`, `self` and others) into these when a program loads.
///
/// ```swift
/// let time = GlobalVariable<Float>(offset: definition.offset)
/// ```
public struct GlobalVariable<Value: ProgramValue>: Hashable, Sendable {
    /// The word offset of the variable among the program's globals.
    public let offset: Int

    /// Creates a variable at `offset`.
    ///
    /// - Parameter offset: The word offset among the globals.
    public init(offset: Int) { self.offset = offset }
}

/// A typed entity field, resolved by name once so code can use it without lookups.
///
/// The generic parameter is the Swift type the field is read and written as. The same field sits at the
/// same offset in every entity.
///
/// ```swift
/// let frame = EntityField<Float>(offset: definition.offset)
/// ```
public struct EntityField<Value: ProgramValue>: Hashable, Sendable {
    /// The word offset of the field within an entity.
    public let offset: Int

    /// Creates a field at `offset`.
    ///
    /// - Parameter offset: The word offset within an entity.
    public init(offset: Int) { self.offset = offset }
}

extension Float {
    /// The value converted the way a C `(int)` cast does on Apple silicon.
    ///
    /// The conversion rounds toward zero, saturates at the `Int32` limits, and turns NaN into zero.
    /// Swift's own conversion traps instead.
    ///
    /// ```swift
    /// (-2.7 as Float).truncatedToInt32  // -2
    /// Float.nan.truncatedToInt32  // 0
    /// ```
    public var truncatedToInt32: Int32 {
        guard !isNaN else { return 0 }
        if self >= 2_147_483_648 { return .max }
        if self <= -2_147_483_648 { return .min }
        return Int32(rounded(.towardZero))
    }
}

extension Double {
    /// The value converted the way a C `(int)` cast does on Apple silicon; see `Float.truncatedToInt32`.
    var truncatedToInt32: Int32 {
        guard !isNaN else { return 0 }
        if self >= 2_147_483_648 { return .max }
        if self <= -2_147_483_648 { return .min }
        return Int32(rounded(.towardZero))
    }
}
