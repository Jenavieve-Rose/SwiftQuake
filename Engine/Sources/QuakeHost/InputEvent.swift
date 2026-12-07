// SPDX-License-Identifier: GPL-2.0-or-later

/// A key going down or up. `name` is the Quake key name used by `bind`; `code` identifies the physical key.
public struct KeyEvent: Sendable, Hashable {
    public let name: String
    public let code: Int
    public let isPressed: Bool

    public init(name: String, code: Int, isPressed: Bool) {
        self.name = name
        self.code = code
        self.isPressed = isPressed
    }

    public static func press(_ name: String, code: Int) -> KeyEvent {
        KeyEvent(name: name, code: code, isPressed: true)
    }

    public static func release(_ name: String, code: Int) -> KeyEvent {
        KeyEvent(name: name, code: code, isPressed: false)
    }
}

/// Input gathered by the platform layer between host frames.
public enum InputEvent: Sendable, Hashable {
    case key(KeyEvent)
    /// Relative pointer movement in points; positive y is down.
    case pointerMotion(SIMD2<Double>)
}
