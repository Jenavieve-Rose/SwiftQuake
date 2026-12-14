// SPDX-License-Identifier: GPL-2.0-or-later
// Follows vkQuake 1.37's cvar.c (Cvar_List_f, johnfitz).

extension ConsoleVariables {
    /// Returns the text of the `cvarlist` command: every registered variable in name order, then the count.
    ///
    /// The order is bytewise, as johnfitz's alphabetical `cvar_vars` lists them. Each line starts with `*` for
    /// an archived variable and `s` for one whose changes are announced, then the name and the value in
    /// quotes. The last line counts the variables shown.
    ///
    /// ```swift
    /// let text = variables.listing(beginningWith: "cl_")
    /// ```
    ///
    /// - Parameter prefix: Only variables whose names start with this are listed, or `nil` for all of them.
    /// - Returns: The listing, ending with a newline.
    public func listing(beginningWith prefix: String? = nil) -> String {
        let names = namesNewestFirst.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
        var text = ""
        var count = 0
        for name in names {
            if let prefix, !name.utf8.starts(with: prefix.utf8) { continue }
            let flags = definition(named: name)?.flags ?? []
            text += flags.contains(.archive) ? "*" : " "
            text += flags.contains(.announce) ? "s" : " "
            text += " \(name) \"\(value(named: name) ?? "")\"\n"
            count += 1
        }
        text += "\(count) cvars"
        if let prefix { text += " beginning with \"\(prefix)\"" }
        return text + "\n"
    }
}
