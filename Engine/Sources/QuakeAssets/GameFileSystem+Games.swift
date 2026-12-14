// SPDX-License-Identifier: GPL-2.0-or-later
// Follows vkQuake 1.37's common.c (COM_Game_f, COM_ModForbiddenChars) and host_cmd.c (Modlist_Add,
// Modlist_AddRoot), as approved for SwiftQuake 2.0 in decision D-29.
import Foundation

extension GameFileSystem {
    /// Returns the game folders beside `id1`, `id1` first and the rest in name order.
    ///
    /// A folder is a game when it holds a `pak0.pak`, a `progs.dat` or a `csprogs.dat`, or a `maps` folder, so
    /// loose-file mods are listed too. Folders with forbidden names (see ``isForbiddenGameName(_:)``) and
    /// `.app` bundles are skipped, and names are lowercased. This follows vkQuake's `Modlist_Add`.
    ///
    /// ```swift
    /// let names = GameFileSystem.games(in: selectedFolder)  // ["id1", "hipnotic", "rogue"]
    /// ```
    ///
    /// - Parameter selected: The folder the player chose: `id1`, or a game folder beside it.
    /// - Returns: The game folder names, or an empty array when the folder can't be resolved or listed.
    public static func games(in selected: URL) -> [String] {
        guard let base = try? gameDirectory(for: selected),
            let siblings = try? contents(of: base.deletingLastPathComponent())
        else { return [] }
        let others = siblings.filter { folder in
            let name = folder.lastPathComponent
            guard isDirectory(folder), folder.standardizedFileURL != base.standardizedFileURL,
                name.lowercased() != "id1", !isForbiddenGameName(name),
                folder.pathExtension.lowercased() != "app",
                let listing = try? contents(of: folder)
            else { return false }
            let hasFile = ["pak0.pak", "progs.dat", "csprogs.dat"].contains { name in
                file(named: name, in: listing).map { !isDirectory($0) } == true
            }
            return hasFile || file(named: "maps", in: listing).map(isDirectory) == true
        }
        return ["id1"] + others.map { $0.lastPathComponent.lowercased() }.sorted()
    }

    /// Returns the stacked folders a `-game` value names: `;` separates them, oldest first.
    ///
    /// ```swift
    /// GameFileSystem.gameNames(from: "hipnotic;mymod")  // ["hipnotic", "mymod"]
    /// ```
    ///
    /// - Parameter value: The text after `-game`.
    /// - Returns: The non-empty folder names in the order given.
    public static func gameNames(from value: String) -> [String] {
        value.split(separator: ";").map(String.init).filter { !$0.isEmpty }
    }

    /// Returns the folders the `game` command's arguments name, oldest first.
    ///
    /// Arguments starting with `-` are stacked beneath the others, and an empty argument is `id1`. `id1`
    /// itself is never in the result, because it is always the base.
    ///
    /// ```swift
    /// GameFileSystem.gameNames(fromCommandArguments: ["mymod", "-hipnotic"])  // ["hipnotic", "mymod"]
    /// ```
    ///
    /// - Parameter arguments: The arguments of the `game` command.
    /// - Returns: The folder names, or `nil` when one isn't a single folder name.
    public static func gameNames(fromCommandArguments arguments: [String]) -> [String]? {
        var names: [String] = []
        for isPrefixedPass in [true, false] {
            for argument in arguments where argument.hasPrefix("-") == isPrefixedPass {
                let name = isPrefixedPass ? String(argument.dropFirst()) : (argument.isEmpty ? "id1" : argument)
                guard !isForbiddenGameName(name) else { return nil }
                if name.lowercased() != "id1" { names.append(name) }
            }
        }
        return names
    }

    /// Returns `true` if `name` can't be a game folder, as `COM_ModForbiddenChars` decides; otherwise, `false`.
    ///
    /// A game must be one folder name, never a path: empty names, `.`, `..`, separators, `:`, quotes, `;`
    /// and NUL bytes are forbidden.
    ///
    /// - Parameter name: The folder name to check.
    /// - Returns: Whether the name is forbidden.
    static func isForbiddenGameName(_ name: String) -> Bool {
        name.isEmpty || name == "." || ["..", "/", "\\", ":", "\"", ";"].contains { name.contains($0) }
            || name.utf8.contains(0)
    }
}
