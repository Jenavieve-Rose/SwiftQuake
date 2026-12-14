// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake cmd.c (Cmd_CompleteCommand) and cvar.c (Cvar_CompleteVariable).

extension CommandInterpreter {
    /// Returns the first command or variable whose name starts with `partial`, for tab completion.
    ///
    /// Commands (built-in and registered) are searched first, in name order; WinQuake searched them newest
    /// first. Variables are searched newest first, as in C. The match ignores case and returns the name as
    /// it was registered for a variable, or in lower case for a command.
    ///
    /// ```swift
    /// let interpreter = CommandInterpreter()
    /// let name = interpreter.completion(of: "sens")  // "sensitivity"
    /// ```
    ///
    /// - Parameter partial: The text typed so far. An empty string completes to nothing.
    /// - Returns: The completed name, or `nil` when `partial` is empty or nothing starts with it.
    public func completion(of partial: String) -> String? {
        guard !partial.isEmpty else { return nil }
        let prefix = partial.lowercased()
        let commands = (Self.builtInNames.union(registeredCommandNames)).sorted()
        if let command = commands.first(where: { $0.hasPrefix(prefix) }) { return command }
        return variables.namesNewestFirst.first { $0.lowercased().hasPrefix(prefix) }
    }
}
