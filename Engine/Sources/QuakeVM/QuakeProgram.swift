// SPDX-License-Identifier: GPL-2.0-or-later
// Layout follows id Software's WinQuake pr_comp.h (dprograms_t, dfunction_t, ddef_t).

/// A compiled QuakeC program, `progs.dat`: the game logic for monsters, weapons and triggers.
///
/// Decoding (`QuakeProgram+Decoding.swift`) validates every operand, jump target and definition,
/// so the interpreter only has to check values that change while the program runs.
///
/// A program is five tables and a block of memory. ``statements`` are the instructions; ``functions``
/// say where each function starts in them (or which engine builtin it is); ``globalDefinitions`` and
/// ``fieldDefinitions`` name the words of global memory and of each entity; ``stringPool`` holds every
/// string the program names; and ``initialGlobals`` is global memory as it is when the program loads.
/// A ``VirtualMachine`` runs a program, and the by-name lookups below resolve the names once so code can
/// use typed handles afterwards.
///
/// Decoding is the same under both engine profiles. ``adapted(to:)`` then returns the program as a profile
/// runs it: unchanged under classic, and with vkQuake's engine fields appended to each entity under extended
/// (ledger L02).
///
/// ```swift
/// let program = try QuakeProgram(data: progsData)
/// let time: GlobalVariable<Float> = try program.global("time")
/// let think = program.function(named: "StartFrame")
/// ```
public struct QuakeProgram: Sendable {
    /// The `progs.dat` format version this reader accepts, as in WinQuake's `PROG_VERSION`.
    public static let version = 6

    /// The checksum of NetQuake's `progdefs.h`.
    ///
    /// Programs built for other engines use other layouts.
    public static let netQuakeCRC = 5927

    /// Globals 0 through 27 hold the return value and the eight three-word parameters.
    public static let reservedGlobalCount = 28

    /// The word offset of the return value among the globals, as in WinQuake's `OFS_RETURN`.
    ///
    /// A vector return value uses this word and the two after it.
    public static let returnOffset = 1

    /// The word offset of the first call parameter among the globals, as in WinQuake's `OFS_PARM0`.
    ///
    /// Each parameter has three words, so parameter `n` starts at `firstParameterOffset + 3 * n`.
    public static let firstParameterOffset = 4

    /// The most parameters a function can take, as in WinQuake's `MAX_PARMS`.
    public static let maximumParameterCount = 8

    /// One instruction.
    ///
    /// Operands that name globals are unsigned word offsets; jump operands are already the absolute index of
    /// the statement to run next.
    ///
    /// Which operands are globals, jumps or unused depends on the ``Opcode``. An unused operand keeps
    /// the signed value that was stored in the file. Decoding has already checked that every global
    /// operand lies inside the program's globals and every jump target inside ``statements``.
    public struct Statement: Equatable, Sendable {
        /// The operation to perform.
        public let opcode: Opcode

        /// The first operand: usually a global's word offset, or a jump target for some opcodes.
        public let a: Int

        /// The second operand, read as `a` is.
        public let b: Int

        /// The third operand, read as `a` is.
        ///
        /// Usually the global that receives the result.
        public let c: Int
    }

    /// A named global or entity field.
    ///
    /// The program has one list of these for its globals (``globalDefinitions``) and one for its entity
    /// fields (``fieldDefinitions``). The same type serves both, as WinQuake's `ddef_t` does.
    public struct Definition: Equatable, Sendable {
        /// The name the program gives the value, such as `time` or `origin`.
        public let name: String

        /// The kind of value stored, without the saved-game flag.
        public let type: QuakeCType

        /// The word offset among the globals, or within each entity.
        public let offset: Int

        /// A Boolean value that indicates whether saved games include the global.
        public let isSaved: Bool
    }

    /// A function the program defines or declares: either QuakeC bytecode or an engine builtin.
    ///
    /// Calls name a function by its index in ``QuakeProgram/functions``; see ``FunctionReference``.
    public struct Function: Equatable, Sendable {
        /// What runs when the function is called.
        ///
        /// The file stores this as one number: a negative `first_statement` is a builtin and a
        /// non-negative one is the index of the first statement.
        public enum Body: Equatable, Sendable {
            /// Implemented by the engine; the number selects the builtin slot.
            case builtin(number: Int)

            /// Runs QuakeC statements, starting at this index in ``QuakeProgram/statements``.
            case bytecode(firstStatement: Int)
        }

        /// The function's name, as the QuakeC source declares it.
        public let name: String

        /// The name of the QuakeC source file that defines the function.
        public let sourceFile: String

        /// Whether the function is a builtin or bytecode, and where it starts.
        public let body: Body

        /// The globals holding this function's parameters and locals, saved across calls.
        public let locals: Range<Int>

        /// Width in words, 1 or 3, of each declared parameter.
        public let parameterWidths: [Int]
    }

    /// The program's system-globals checksum; decoding only accepts ``netQuakeCRC``.
    public let crc: Int

    /// Every instruction, in file order.
    ///
    /// Functions start at indices into this array.
    public let statements: [Statement]

    /// The program's global variables, in file order.
    ///
    /// If two share a name, ``globalDefinition(named:)`` finds the first.
    public let globalDefinitions: [Definition]

    /// The program's entity fields, in file order.
    ///
    /// If two share a name, ``fieldDefinition(named:)`` finds the first. In a program adapted to the extended
    /// profile, the engine fields that the program doesn't define follow its own (``adapted(to:)``, ledger
    /// L02).
    public internal(set) var fieldDefinitions: [Definition]

    /// Every function, in file order.
    ///
    /// Index 0 is never called: a function reference of 0 means none.
    public let functions: [Function]

    /// The string pool.
    ///
    /// Offset 0 is the empty string.
    public let stringPool: [UInt8]

    /// Global values when the program loads.
    public let initialGlobals: [UInt32]

    /// The number of 32-bit words each entity has: the program's `entityfields`.
    ///
    /// Adapting the program to the extended profile adds the words of the engine fields it appends
    /// (``adapted(to:)``, ledger L02).
    public internal(set) var wordsPerEntity: Int

    /// The first global definition of each name.
    let globalsByName: [String: Definition]

    /// The first field definition of each name, including any engine fields appended by ``adapted(to:)``.
    var fieldsByName: [String: Definition]

    /// The index in ``functions`` of the first function of each name.
    let functionsByName: [String: Int]

    // MARK: Lookup

    /// Returns the definition of the global named `name`.
    ///
    /// WinQuake searches definitions in order, so the first of two equal names wins.
    ///
    /// - Parameter name: The global's name in the QuakeC source.
    /// - Returns: The definition, or `nil` if the program has no such global.
    public func globalDefinition(named name: String) -> Definition? { globalsByName[name] }

    /// Returns the definition of the entity field named `name`.
    ///
    /// As with globals, the first of two equal names wins. In a program adapted to the extended profile, the
    /// result may be an engine field such as `alpha` (``adapted(to:)``).
    ///
    /// - Parameter name: The field's name in the QuakeC source.
    /// - Returns: The definition, or `nil` if the program has no such field.
    public func fieldDefinition(named name: String) -> FieldDefinition? { fieldsByName[name] }

    /// Returns a reference to the function named `name`.
    ///
    /// - Parameter name: The function's name in the QuakeC source.
    /// - Returns: A reference to the first function of that name, or `nil` if there is none.
    public func function(named name: String) -> FunctionReference? {
        functionsByName[name].map(FunctionReference.init(index:))
    }

    /// Returns the function that `reference` names.
    ///
    /// - Parameter reference: An index into ``functions``, such as a value read from a QuakeC field.
    /// - Returns: The function, or `nil` if the index is outside ``functions``.
    public func function(_ reference: FunctionReference) -> Function? {
        functions.indices.contains(reference.index) ? functions[reference.index] : nil
    }

    /// Resolves a global by name, checking that its declared type matches `Value`.
    ///
    /// ```swift
    /// let time: GlobalVariable<Float> = try program.global("time")
    /// ```
    ///
    /// - Parameters:
    ///   - name: The global's name in the QuakeC source.
    ///   - type: The Swift type to read the global as. Inferred from the result when omitted.
    /// - Returns: A handle holding the global's word offset.
    /// - Throws: ``VirtualMachineError/Fault`` when the program has no global called `name`, or when
    ///   its QuakeC type can't be read as `Value`.
    public func global<Value: ProgramValue>(
        _ name: String, as type: Value.Type = Value.self
    ) throws(VirtualMachineError.Fault) -> GlobalVariable<Value> {
        GlobalVariable(offset: try Self.offset(of: globalsByName[name], named: name, as: type))
    }

    /// Resolves an entity field by name, checking that its declared type matches `Value`.
    ///
    /// ```swift
    /// let origin: EntityField<SIMD3<Float>> = try program.field("origin")
    /// ```
    ///
    /// - Parameters:
    ///   - name: The field's name in the QuakeC source.
    ///   - type: The Swift type to read the field as. Inferred from the result when omitted.
    /// - Returns: A handle holding the field's word offset within an entity.
    /// - Throws: ``VirtualMachineError/Fault`` when the program has no field called `name`, or when
    ///   its QuakeC type can't be read as `Value`.
    public func field<Value: ProgramValue>(
        _ name: String, as type: Value.Type = Value.self
    ) throws(VirtualMachineError.Fault) -> EntityField<Value> {
        EntityField(offset: try Self.offset(of: fieldsByName[name], named: name, as: type))
    }

    /// Returns the word offset of a definition after checking that it can be read as `Value`.
    ///
    /// - Parameters:
    ///   - definition: The definition that a name lookup found, or `nil` if it found none.
    ///   - name: The name that was looked up, reported in the error.
    ///   - type: The Swift type the caller wants to read the value as.
    /// - Returns: The definition's word offset.
    /// - Throws: ``VirtualMachineError/Fault`` when `definition` is `nil` or has a type `Value` can't
    ///   represent.
    private static func offset<Value: ProgramValue>(
        of definition: Definition?, named name: String, as type: Value.Type
    ) throws(VirtualMachineError.Fault) -> Int {
        guard let definition else { throw .missingDefinition(name) }
        guard Value.canRepresent(definition.type) else { throw .wrongType(name: name, found: definition.type) }
        return definition.offset
    }
}

/// An entity field's definition: its name, type and word offset within every entity.
public typealias FieldDefinition = QuakeProgram.Definition
/// A global variable's definition.
public typealias GlobalDefinition = QuakeProgram.Definition
