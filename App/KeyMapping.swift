// SPDX-License-Identifier: GPL-2.0-or-later
// Stands in for the scan-code table of id Software's WinQuake in_win.c and vid_win.c (scantokey,
// MapKey): Mac virtual key codes become Quake key numbers.
import AppKit
import QuakeCommands

/// Translates Mac keyboard and mouse events into Quake keys.
///
/// A Quake key is a one-byte number: printable ASCII stands for itself, and the function keys, arrows,
/// mouse buttons and so on have numbers of their own. This type is the Mac's counterpart of WinQuake's
/// scan-code table (`scantokey` in `vid_win.c`). Keys that sit in the same place on every layout are found by
/// their virtual key code; letters, digits and punctuation are found by the character they type, so
/// non-US layouts bind what the keys print. It has no instances; `GameView` calls its static members.
///
/// ```swift
/// guard let key = KeyMapping.key(for: event) else { return }
/// controller?.enqueue(.key(KeyEvent(key: key, isPressed: true)))
/// ```
enum KeyMapping {
    /// Keys found by their place on the keyboard, whatever the layout prints on them.
    ///
    /// The table maps a Mac virtual key code to a Quake key: Return and keypad Enter, Tab, Space, Delete,
    /// Escape, forward Delete, the editing and arrow keys, the function keys (as key numbers 135 to 146) and
    /// the console key.
    private static let special: [UInt16: Key] = [
        36: .enter, 76: .enter, 48: .tab, 49: .space, 51: .backspace, 53: .escape, 117: .delete,
        114: .insert, 115: .home, 119: .end, 116: .pageUp, 121: .pageDown,
        123: .leftArrow, 124: .rightArrow, 125: .downArrow, 126: .upArrow,
        122: Key(number: 135), 120: Key(number: 136), 99: Key(number: 137), 118: Key(number: 138),
        96: Key(number: 139), 97: Key(number: 140), 98: Key(number: 141), 100: Key(number: 142),
        101: Key(number: 143), 109: Key(number: 144), 103: Key(number: 145), 111: Key(number: 146),
        // The key left of 1 is the console key on every layout, as Quake's backquote.
        50: Key(number: UInt8(ascii: "`")), 10: Key(number: UInt8(ascii: "`")),
    ]

    /// Returns the Quake key for a key-down or key-up event, unshifted, as WinQuake's scan-code table gives
    /// it.
    ///
    /// A key in the position table wins. Any other key gives its first character with modifiers ignored,
    /// lowercased, if that is printable ASCII (33 to 126). Characters outside that range have no key.
    ///
    /// ```swift
    /// let key = KeyMapping.key(for: event)  // `w` for either W or shift-W
    /// ```
    ///
    /// - Parameter event: A key-down or key-up event.
    /// - Returns: The Quake key, or `nil` when the event's key has none.
    static func key(for event: NSEvent) -> Key? {
        if let key = special[event.keyCode] { return key }
        guard let scalar = event.charactersIgnoringModifiers?.lowercased().unicodeScalars.first,
            scalar.isASCII, (33...126).contains(scalar.value)
        else { return nil }
        return Key(number: UInt8(scalar.value))
    }

    /// The modifier keys Quake binds: shift, control and option (as alt).
    ///
    /// Command stays with the Mac.
    ///
    /// Each entry pairs an AppKit modifier flag with the Quake key it stands for. Modifier changes arrive as
    /// flag changes rather than key events, so `GameView` compares the flags with the keys it holds down.
    static let modifiers: [(flag: NSEvent.ModifierFlags, key: Key)] = [
        (.shift, .shift), (.control, .control), (.option, .alt),
    ]

    /// Returns the Quake key for an AppKit mouse button number, from `K_MOUSE1` to `K_MOUSE3`.
    ///
    /// - Parameter button: The event's `buttonNumber`: 0 is the left button and 1 the right. Any other
    ///   number gives the third key.
    /// - Returns: `.mouse1`, `.mouse2` or `.mouse3`.
    static func mouseKey(button: Int) -> Key {
        switch button {
        case 0: .mouse1
        case 1: .mouse2
        default: .mouse3
        }
    }
}
