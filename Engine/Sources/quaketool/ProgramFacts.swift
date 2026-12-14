// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeVM

/// The summary of a compiled QuakeC program that `quaketool program` prints.
///
/// ``ToolCommand/run()`` loads the game's `progs.dat`, wraps it in one of these and prints its `description`.
/// The description has one fact on each line, as a name followed by a number: the format version this engine
/// reads, the program's checksum, then the counts of statements, functions, globals, global definitions and
/// field definitions, and the number of words each entity takes.
///
/// ```swift
/// let program = try QuakeProgram(data: file.contents, file: file.path)
/// print(ProgramFacts(program).description, terminator: "")
/// // version 6
/// // crc 5927
/// // statements …
/// ```
struct ProgramFacts: CustomStringConvertible {
    /// The program the facts are read from.
    let program: QuakeProgram

    /// Creates a summary of `program`.
    ///
    /// - Parameter program: The decoded `progs.dat` to describe.
    init(_ program: QuakeProgram) {
        self.program = program
    }

    var description: String {
        """
        version \(QuakeProgram.version)
        crc \(program.crc)
        statements \(program.statements.count)
        functions \(program.functions.count)
        globals \(program.initialGlobals.count)
        global definitions \(program.globalDefinitions.count)
        field definitions \(program.fieldDefinitions.count)
        words per entity \(program.wordsPerEntity)

        """
    }
}
