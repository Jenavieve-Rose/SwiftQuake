// SPDX-License-Identifier: GPL-2.0-or-later
// Follows vkQuake 1.37's common.c (COM_Game_f, COM_SwitchGame), as approved for SwiftQuake 2.0 in D-29.
import QuakeAssets
import QuakeCommands
import QuakeFoundation

extension LocalGame {
    /// `game`: with no argument, prints the search path. With folder names, asks the app to switch to them.
    /// The app then does what `COM_SwitchGame` does: writes the configuration, ends the game, opens the new
    /// search path and runs its `quake.rc`.
    mutating func switchGame(_ command: ConsoleCommand, variables: ConsoleVariables) -> String {
        let current = assets.files.gameDescription
        guard command.arguments.count > 0 else { return "\"game\" is \"\(current)\"\n" }
        guard QuakeNumber.value(of: variables.value(named: "registered") ?? "0") != 0 else {
            return "You must have the registered version to use modified games\n"
        }
        guard let names = GameFileSystem.gameNames(fromCommandArguments: command.arguments) else {
            return "gamedir should be a single directory name, not a path\n"
        }
        let requested = names.isEmpty ? "id1" : names.joined(separator: ";")
        guard requested.lowercased() != current.lowercased() else { return "\"game\" is already \"\(current)\"\n" }
        requestedGames = names
        return ""
    }
}
