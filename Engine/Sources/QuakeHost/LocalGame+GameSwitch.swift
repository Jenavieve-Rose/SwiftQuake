// SPDX-License-Identifier: GPL-2.0-or-later
// Follows vkQuake 1.37's common.c (COM_Game_f, COM_SwitchGame), as approved for SwiftQuake 2.0 in D-29.
import QuakeAssets
import QuakeCommands
import QuakeFoundation

extension LocalGame {
    /// Runs the `game` command, following vkQuake's `COM_Game_f`.
    ///
    /// With no argument, it returns the current search path. With folder names, it asks the app to switch to
    /// them by setting `requestedGames` and returns nothing. The app then does what `COM_SwitchGame` does:
    /// writes the configuration, ends the game, opens the new search path and runs its `quake.rc`.
    ///
    /// ```swift
    /// let output = game.switchGame(command, variables: variables)
    /// if let names = game.requestedGames { /* The app reopens with `names` stacked on `id1`. */ }
    /// ```
    ///
    /// - Parameters:
    ///   - command: The `game` command with its arguments.
    ///   - variables: The console variables, read for `registered`.
    /// - Returns: The text to print: the search path, an error message, or an empty string when a switch was
    ///   requested.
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
