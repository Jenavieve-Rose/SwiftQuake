// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeCommands

/// A key going down or up.
public struct KeyEvent: Sendable, Hashable {
    public let key: Key
    public let isPressed: Bool

    public init(key: Key, isPressed: Bool) {
        self.key = key
        self.isPressed = isPressed
    }

    public static func press(_ key: Key) -> KeyEvent {
        KeyEvent(key: key, isPressed: true)
    }

    public static func release(_ key: Key) -> KeyEvent {
        KeyEvent(key: key, isPressed: false)
    }
}

/// Input gathered by the platform layer between host frames.
public enum InputEvent: Sendable, Hashable {
    case key(KeyEvent)
    /// Relative pointer movement in points; positive y is down.
    case pointerMotion(SIMD2<Double>)
}
