// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake cmd.c (Cmd_CompleteCommand) and cvar.c (Cvar_CompleteVariable).

extension CommandInterpreter {
    /// The console's tab completion: a command whose name starts with `partial`, else a variable's. Commands
    /// are searched in name order (WinQuake searched newest first); variables newest first, as in C.
    public func completion(of partial: String) -> String? {
        guard !partial.isEmpty else { return nil }
        let prefix = partial.lowercased()
        let commands = (Self.builtInNames.union(registeredCommandNames)).sorted()
        if let command = commands.first(where: { $0.hasPrefix(prefix) }) { return command }
        return variables.namesNewestFirst.first { $0.lowercased().hasPrefix(prefix) }
    }
}
