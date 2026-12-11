// SPDX-License-Identifier: GPL-2.0-or-later
// Follows vkQuake 1.37's cvar.c (Cvar_List_f, johnfitz).

extension ConsoleVariables {
    /// `cvarlist [prefix]`: every registered variable in name order, as johnfitz's alphabetical `cvar_vars` lists
    /// them. A `*` marks an archived variable and an `s` one whose changes are announced; then the count.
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
