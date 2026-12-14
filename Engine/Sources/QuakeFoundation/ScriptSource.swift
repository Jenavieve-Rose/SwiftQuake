// SPDX-License-Identifier: GPL-2.0-or-later

/// A type that supplies the text of console scripts named by `exec`, such as `default.cfg`.
///
/// The command interpreter asks its source for a script by file name when it runs `exec`. A source might
/// look in a game's pack files, a user's configuration folder, or both; a name it doesn't have gives
/// `nil` and the command reports that the file doesn't exist.
///
/// ```swift
/// struct OneScript: ScriptSource {
///     func script(named name: String) -> String? {
///         name == "autoexec.cfg" ? "echo hello\n" : nil
///     }
/// }
/// ```
public protocol ScriptSource: Sendable {
    /// Returns the text of the script called `name`, or `nil` if there isn't one.
    ///
    /// - Parameter name: The script's file name as typed after `exec`, such as `default.cfg`.
    /// - Returns: The script's text, or `nil` when this source has no script by that name.
    func script(named name: String) -> String?
}

/// A script source with nothing in it, for hosts that have not selected game data.
///
/// Every request returns `nil`, so `exec` finds no file. `CommandInterpreter` uses it as its
/// default until a host supplies a real source.
///
/// ```swift
/// let interpreter = CommandInterpreter(scripts: NoScripts())
/// ```
public struct NoScripts: ScriptSource {
    /// Creates an empty script source.
    public init() {}

    /// Returns `nil` for every name, because this source holds no scripts.
    ///
    /// - Parameter name: The requested script's file name, which is ignored.
    /// - Returns: Always `nil`.
    public func script(named name: String) -> String? { nil }
}
