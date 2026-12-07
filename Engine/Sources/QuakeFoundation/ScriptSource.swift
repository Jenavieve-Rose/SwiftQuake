// SPDX-License-Identifier: GPL-2.0-or-later

/// Supplies the text of console scripts named by `exec`, such as `default.cfg`.
public protocol ScriptSource: Sendable {
    func script(named name: String) -> String?
}

/// A script source with nothing in it, for hosts that have not selected game data.
public struct NoScripts: ScriptSource {
    public init() {}
    public func script(named name: String) -> String? { nil }
}
