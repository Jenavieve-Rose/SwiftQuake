// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeVM

/// The summary `quaketool program` prints.
struct ProgramFacts: CustomStringConvertible {
    let program: QuakeProgram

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
