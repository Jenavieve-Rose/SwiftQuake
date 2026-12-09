// SPDX-License-Identifier: GPL-2.0-or-later
// File layout follows id Software's WinQuake pr_comp.h (dprograms_t) and pr_edict.c (PR_LoadProgs).
import Foundation
import QuakeFoundation

extension QuakeProgram {
    private static let statementSize = 8
    private static let definitionSize = 8
    private static let functionSize = 36
    private static let maximumEntityWords = 65_536
    /// The high bit of a definition's type marks globals that saved games include.
    private static let savedDefinitionFlag: UInt16 = 0x8000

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
    private static func readIdentity(from header: inout BinaryReader) throws -> Int {
        let version = try header.readInt(as: Int32.self)
        try header.require(version == Self.version, "expected QuakeC version \(Self.version), found \(version)")
        let crc = try header.readInt(as: Int32.self)
        try header.require(
            crc == Self.netQuakeCRC, "expected NetQuake system globals (CRC \(Self.netQuakeCRC)), found \(crc)")
        return crc
    }

    /// Reads the string table, which must start and end with NUL.
    private static func readStrings(from section: inout Section) throws -> StringPool {
        let pool = try section.reader.readByteArray(section.count)
        try section.reader.require(pool.first == 0 && pool.last == 0, "the string table must start and end with NUL")
        return StringPool(bytes: pool, reader: section.reader)
    }

    private typealias Section = (reader: BinaryReader, count: Int)

    private static func section(_ name: String, recordSize: Int, in header: inout BinaryReader) throws -> Section {
        let offset = try header.readInt(as: Int32.self)
        let count = try header.validatedCount(try header.readInt(as: Int32.self), recordSize: recordSize)
        return (try header.subreader(at: offset, length: count * recordSize, section: name), count)
    }

    /// Resolves names in the string pool, reporting bad offsets against the record being read.
    private struct StringPool {
        let bytes: [UInt8]
        let reader: BinaryReader

        func string(at offset: Int, for record: BinaryReader) throws -> String {
            try record.require(bytes.indices.contains(offset), "invalid string offset \(offset)")
            return NetworkMessage.text(from: bytes[offset...].prefix { $0 != 0 })
        }
    }

    private static func definitions(
        from section: inout Section, strings: StringPool, limit: Int
    ) throws -> [Definition] {
        try (0..<section.count).map { _ in
            let rawType = try section.reader.read(UInt16.self)
            let offset = try section.reader.readInt(as: UInt16.self)
            let name = try strings.string(at: section.reader.readInt(as: Int32.self), for: section.reader)
            guard let type = QuakeCType(rawValue: rawType & ~savedDefinitionFlag) else {
                throw section.reader.error("unknown type \(rawType & ~savedDefinitionFlag) for \(name)")
            }
            try section.reader.require(offset + type.wordCount <= limit, "\(name) lies outside its storage")
            return Definition(name: name, type: type, offset: offset, isSaved: rawType & savedDefinitionFlag != 0)
        }
    }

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

    private static func firstByName<Value>(_ pairs: [(String, Value)]) -> [String: Value] {
        Dictionary(pairs, uniquingKeysWith: { first, _ in first })
    }
}
