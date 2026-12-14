// SPDX-License-Identifier: GPL-2.0-or-later
// File layout follows id Software's WinQuake pr_comp.h (dprograms_t) and pr_edict.c (PR_LoadProgs).
import Foundation
import QuakeFoundation

extension QuakeProgram {
    /// The size of one statement record in `progs.dat`, in bytes: an opcode and three operands of 16 bits.
    private static let statementSize = 8

    /// The size of one global or field definition record, in bytes: a type, an offset and a name offset.
    private static let definitionSize = 8

    /// The size of one function record, in bytes.
    private static let functionSize = 36

    /// The largest entity size, in words, that decoding accepts; a program that asks for more is rejected.
    private static let maximumEntityWords = 65_536

    /// The high bit of a definition's type marks globals that saved games include.
    private static let savedDefinitionFlag: UInt16 = 0x8000

    /// Creates a program by decoding the bytes of a `progs.dat` file.
    ///
    /// Decoding follows WinQuake's `PR_LoadProgs` and checks everything the interpreter would otherwise
    /// have to check on every instruction: the version and system-globals CRC, that every section lies
    /// inside the file, that every global operand lies inside the globals, that every jump lands on a
    /// statement, and that every definition and function fits its storage.
    ///
    /// ```swift
    /// let program = try QuakeProgram(data: try Data(contentsOf: url), file: "progs.dat")
    /// let spawn = program.function(named: "worldspawn")
    /// ```
    ///
    /// - Parameters:
    ///   - data: The contents of the file.
    ///   - file: The file's name, used in error messages.
    /// - Throws: A malformed-data error naming `file` when the file is truncated, has another version
    ///   or CRC than NetQuake's, or fails any of the checks above.
    public init(data: Data, file: String = "progs.dat") throws {
        var header = BinaryReader(data, file: file)
        crc = try Self.readIdentity(from: &header)

        var statementSection = try Self.section("statements", recordSize: Self.statementSize, in: &header)
        var globalDefinitionSection = try Self.section(
            "global definitions", recordSize: Self.definitionSize, in: &header)
        var fieldDefinitionSection = try Self.section("field definitions", recordSize: Self.definitionSize, in: &header)
        var functionSection = try Self.section("functions", recordSize: Self.functionSize, in: &header)
        var stringSection = try Self.section("strings", recordSize: 1, in: &header)
        var globalSection = try Self.section("globals", recordSize: 4, in: &header)
        wordsPerEntity = try header.readInt(as: Int32.self)
        try header.require(
            (1...Self.maximumEntityWords).contains(wordsPerEntity), "invalid entity size \(wordsPerEntity) words")

        let strings = try Self.readStrings(from: &stringSection)
        stringPool = strings.bytes

        initialGlobals = try (0..<globalSection.count).map { _ in try globalSection.reader.read(UInt32.self) }
        let globalCount = initialGlobals.count
        try globalSection.reader.require(
            globalCount >= Self.reservedGlobalCount, "missing the return and parameter globals")

        globalDefinitions = try Self.definitions(from: &globalDefinitionSection, strings: strings, limit: globalCount)
        fieldDefinitions = try Self.definitions(from: &fieldDefinitionSection, strings: strings, limit: wordsPerEntity)
        let statementCount = statementSection.count
        statements = try (0..<statementCount).map { index in
            try Self.readStatement(
                index: index, from: &statementSection.reader, statementCount: statementCount, globalCount: globalCount)
        }
        let functions = try (0..<functionSection.count).map { _ in
            try Self.readFunction(
                from: &functionSection.reader, strings: strings, statementCount: statementCount,
                globalCount: globalCount)
        }

        self.functions = functions
        globalsByName = Self.firstByName(globalDefinitions.map { ($0.name, $0) })
        fieldsByName = Self.firstByName(fieldDefinitions.map { ($0.name, $0) })
        functionsByName = Self.firstByName(functions.indices.map { (functions[$0].name, $0) })
    }

    /// Checks the version and the system-globals CRC; returns the CRC.
    ///
    /// - Parameter header: The reader at the start of the file; it moves past the two numbers.
    /// - Returns: The CRC the file records.
    /// - Throws: A malformed-data error when the version isn't ``version`` or the CRC isn't ``netQuakeCRC``.
    private static func readIdentity(from header: inout BinaryReader) throws -> Int {
        let version = try header.readInt(as: Int32.self)
        try header.require(version == Self.version, "expected QuakeC version \(Self.version), found \(version)")
        let crc = try header.readInt(as: Int32.self)
        try header.require(
            crc == Self.netQuakeCRC, "expected NetQuake system globals (CRC \(Self.netQuakeCRC)), found \(crc)")
        return crc
    }

    /// Reads the string table, which must start and end with NUL.
    ///
    /// - Parameter section: The string section of the file; its count is the table's length in bytes.
    /// - Returns: The table's bytes, with a reader for reporting errors.
    /// - Throws: A malformed-data error when the section is short or doesn't start and end with NUL.
    private static func readStrings(from section: inout Section) throws -> StringPool {
        let pool = try section.reader.readByteArray(section.count)
        try section.reader.require(pool.first == 0 && pool.last == 0, "the string table must start and end with NUL")
        return StringPool(bytes: pool, reader: section.reader)
    }

    /// A section of the file: a reader positioned at its first record, and the number of records.
    private typealias Section = (reader: BinaryReader, count: Int)

    /// Reads a section's offset and record count from the header, and opens a reader over the section.
    ///
    /// - Parameters:
    ///   - name: The section's name, used in error messages.
    ///   - recordSize: The size of one record in bytes.
    ///   - header: The reader over the file's header; it moves past the section's offset and count.
    /// - Returns: A reader over exactly the section's bytes, and its record count.
    /// - Throws: A malformed-data error when the count is invalid or the section lies outside the file.
    private static func section(_ name: String, recordSize: Int, in header: inout BinaryReader) throws -> Section {
        let offset = try header.readInt(as: Int32.self)
        let count = try header.validatedCount(try header.readInt(as: Int32.self), recordSize: recordSize)
        return (try header.subreader(at: offset, length: count * recordSize, section: name), count)
    }

    /// Resolves names in the string pool, reporting bad offsets against the record being read.
    ///
    /// Definitions and functions store their names as byte offsets into the string table. Decoding makes
    /// one pool after reading the table and passes it to each reader that resolves a name.
    private struct StringPool {
        /// The whole string table, including every NUL terminator.
        let bytes: [UInt8]

        /// A reader positioned in the string section, from which errors are reported.
        let reader: BinaryReader

        /// Returns the NUL-terminated text that starts at `offset`.
        ///
        /// - Parameters:
        ///   - offset: The byte offset into the string table.
        ///   - record: The reader of the record that holds the offset, used in the error message.
        /// - Returns: The text, up to but not including the NUL.
        /// - Throws: A malformed-data error when `offset` lies outside the table.
        func string(at offset: Int, for record: BinaryReader) throws -> String {
            try record.require(bytes.indices.contains(offset), "invalid string offset \(offset)")
            return NetworkMessage.text(from: bytes[offset...].prefix { $0 != 0 })
        }
    }

    /// Reads a section of global or field definitions.
    ///
    /// - Parameters:
    ///   - section: The definition section; its reader moves past every record.
    ///   - strings: The string pool that the names are looked up in.
    ///   - limit: The number of words the definitions may address: the globals' count, or the words in
    ///     an entity.
    /// - Returns: The definitions in file order.
    /// - Throws: A malformed-data error when a name offset is invalid or a definition doesn't fit inside `limit`
    ///   words.
    private static func definitions(
        from section: inout Section, strings: StringPool, limit: Int
    ) throws -> [Definition] {
        try (0..<section.count).map { _ in
            let rawType = try section.reader.read(UInt16.self)
            let offset = try section.reader.readInt(as: UInt16.self)
            let name = try strings.string(at: section.reader.readInt(as: Int32.self), for: section.reader)
            let type = QuakeCType(rawValue: rawType & ~savedDefinitionFlag) ?? .unknown
            try section.reader.require(offset + type.wordCount <= limit, "\(name) lies outside its storage")
            return Definition(name: name, type: type, offset: offset, isSaved: rawType & savedDefinitionFlag != 0)
        }
    }

    /// Reads one statement and turns its operands into global offsets or absolute jump targets.
    ///
    /// - Parameters:
    ///   - index: The statement's position, which a jump offset is relative to.
    ///   - reader: The reader over the statement section; it moves past one record.
    ///   - statementCount: The number of statements, which every jump target must be inside.
    ///   - globalCount: The number of globals, which every global operand must be inside.
    /// - Returns: The statement, with jump operands replaced by the index of the statement to run next.
    /// - Throws: A malformed-data error when the opcode is unknown, a global operand reaches past the
    ///   globals, or a jump leaves the program.
    private static func readStatement(
        index: Int, from reader: inout BinaryReader, statementCount: Int, globalCount: Int
    ) throws -> Statement {
        let rawOpcode = try reader.read(UInt16.self)
        guard let opcode = Opcode(rawValue: rawOpcode) else { throw reader.error("unknown opcode \(rawOpcode)") }
        let operands = [try reader.read(Int16.self), try reader.read(Int16.self), try reader.read(Int16.self)]
        let uses = opcode.operandUses
        let decoded = try zip(operands, [uses.a, uses.b, uses.c]).map { operand, use in
            switch use {
            case .unused:
                return Int(operand)
            case .global(let width):
                let offset = Int(UInt16(bitPattern: operand))
                try reader.require(offset + width <= globalCount, "statement \(index) reads past the globals")
                return offset
            case .jumpOffset:
                let target = index + Int(operand)
                try reader.require(
                    (0..<statementCount).contains(target), "statement \(index) jumps outside the program")
                return target
            }
        }
        return Statement(opcode: opcode, a: decoded[0], b: decoded[1], c: decoded[2])
    }

    /// Reads one function record.
    ///
    /// A negative first statement marks a builtin, which the engine implements; its negated value is
    /// the builtin's number.
    ///
    /// - Parameters:
    ///   - reader: The reader over the function section; it moves past one record.
    ///   - strings: The string pool that the name and source file are looked up in.
    ///   - statementCount: The number of statements, which a bytecode function must start inside.
    ///   - globalCount: The number of globals, which the function's locals and parameters must fit in.
    /// - Returns: The function.
    /// - Throws: A malformed-data error when a name offset is invalid, the parameter count is above
    ///   ``maximumParameterCount``, or the locals, parameters or first statement lie outside the program.
    private static func readFunction(
        from reader: inout BinaryReader, strings: StringPool, statementCount: Int, globalCount: Int
    ) throws -> Function {
        let firstStatement = try reader.readInt(as: Int32.self)
        let firstLocal = try reader.readInt(as: Int32.self)
        let localCount = try reader.readInt(as: Int32.self)
        try reader.skip(4)  // profile counter, used only by the C engine's profiler
        let name = try strings.string(at: reader.readInt(as: Int32.self), for: reader)
        let sourceFile = try strings.string(at: reader.readInt(as: Int32.self), for: reader)
        let parameterCount = try reader.readInt(as: Int32.self)
        let widths = try reader.readByteArray(maximumParameterCount).map(Int.init)
        try reader.require(
            (0...maximumParameterCount).contains(parameterCount), "\(name) declares \(parameterCount) parameters")
        try reader.require(
            firstLocal >= 0 && localCount >= 0 && firstLocal + localCount <= globalCount,
            "\(name) keeps its locals outside the globals")
        let parameterWidths = Array(widths.prefix(parameterCount))
        let body: Function.Body
        if firstStatement < 0 {
            body = .builtin(number: -firstStatement)
        } else {
            try reader.require(firstStatement < statementCount, "\(name) starts outside the program")
            // PR_EnterFunction copies `parm_size` words per parameter, and parameters lie three words apart. The 2021
            // re-release's progs declare engine extensions (`ex_bprint` and others) with widths of 0 and statement 0,
            // which WinQuake runs as an immediate return.
            try reader.require(
                parameterWidths.allSatisfy { (0...3).contains($0) }
                    && firstLocal + parameterWidths.reduce(0, +) <= globalCount,
                "\(name) has invalid parameters")
            body = .bytecode(firstStatement: firstStatement)
        }
        return Function(
            name: name, sourceFile: sourceFile, body: body,
            locals: firstLocal..<firstLocal + localCount, parameterWidths: parameterWidths)
    }

    /// Builds a lookup table from names to values in which the first of two equal names wins.
    ///
    /// - Parameter pairs: Each name with its value, in file order.
    /// - Returns: A dictionary that keeps the first value for each name, as WinQuake's linear search does.
    private static func firstByName<Value>(_ pairs: [(String, Value)]) -> [String: Value] {
        Dictionary(pairs, uniquingKeysWith: { first, _ in first })
    }
}
