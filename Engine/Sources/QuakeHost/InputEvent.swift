// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeCommands

/// A key going down or up.
///
/// The platform layer makes one for each key, mouse button or mouse wheel notch it sees, wraps it in an
/// ``InputEvent/key(_:)`` and queues it on the host, which runs it through its key bindings, the console, the
/// chat line or the menus (WinQuake's `Key_Event`).
///
/// ```swift
/// host.enqueue(.key(.press(.enter)))
/// host.enqueue(.key(.release(.enter)))
/// ```
public struct KeyEvent: Sendable, Hashable {
    /// The key, mouse button or mouse wheel direction that changed.
    public let key: Key

    /// A Boolean value that indicates whether the key went down (`true`) or came up (`false`).
    public let isPressed: Bool

    /// Creates an event for `key` going down or up.
    ///
    /// - Parameters:
    ///   - key: The key that changed.
    ///   - isPressed: `true` when the key went down; `false` when it came up.
    public init(key: Key, isPressed: Bool) {
        self.key = key
        self.isPressed = isPressed
    }

    /// Returns an event for `key` going down.
    ///
    /// - Parameter key: The key that went down.
    /// - Returns: An event whose ``isPressed`` is `true`.
    public static func press(_ key: Key) -> KeyEvent {
        KeyEvent(key: key, isPressed: true)
    }

    /// Returns an event for `key` coming up.
    ///
    /// - Parameter key: The key that came up.
    /// - Returns: An event whose ``isPressed`` is `false`.
    public static func release(_ key: Key) -> KeyEvent {
        KeyEvent(key: key, isPressed: false)
    }
}

/// Input gathered by the platform layer between host frames.
///
/// The platform layer queues events with `GameHost.enqueue(_:)` as they arrive. The host handles them in
/// order at the start of its next frame: key events go through the key bindings and the screen, and pointer
/// motion is added up and turns the view while the keys go to the game.
///
/// ```swift
/// host.enqueue(.key(.press(.escape)))
/// host.enqueue(.pointerMotion(SIMD2(12, -3)))
/// ```
public enum InputEvent: Sendable, Hashable {
    /// A key, mouse button or mouse wheel notch going down or up.
    case key(KeyEvent)

    /// Relative pointer movement in points; positive y is down.
    case pointerMotion(SIMD2<Double>)
}
