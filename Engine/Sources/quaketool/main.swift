// SPDX-License-Identifier: GPL-2.0-or-later
// quaketool: headless inspection of game data, for tests and the C parity checks.
import Foundation

/// The command-line arguments after the program's name, which ``ToolCommand`` parses.
let arguments = Array(CommandLine.arguments.dropFirst())
do {
    let command = try ToolCommand(arguments: arguments)
    let output = try command.run()
    FileHandle.standardOutput.write(Data(output))
} catch {
    FileHandle.standardError.write(Data("quaketool: \(error)\n".utf8))
    FileHandle.standardError.write(Data(ToolCommand.usage.utf8))
    exit(1)
}
