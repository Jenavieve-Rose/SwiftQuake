// SPDX-License-Identifier: GPL-2.0-or-later
// Stands in for the scan-code table of id Software's WinQuake in_win.c and vid_win.c (scantokey,
// MapKey): Mac virtual key codes become Quake key numbers.
import AppKit
import QuakeCommands

/// Translates Mac keyboard and mouse events into Quake keys.
enum KeyMapping {
    /// Keys found by their place on the keyboard, whatever the layout prints on them.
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

    /// The Quake key for a key-down or key-up event, unshifted, as WinQuake's scan-code table gives it.
    static func key(for event: NSEvent) -> Key? {
        if let key = special[event.keyCode] { return key }
        guard let scalar = event.charactersIgnoringModifiers?.lowercased().unicodeScalars.first,
            scalar.isASCII, (33...126).contains(scalar.value)
        else { return nil }
        return Key(number: UInt8(scalar.value))
    }

    /// The modifier keys Quake binds: shift, control and option (as alt). Command stays with the Mac.
    static let modifiers: [(flag: NSEvent.ModifierFlags, key: Key)] = [
        (.shift, .shift), (.control, .control), (.option, .alt),
    ]

    /// `K_MOUSE1` to `K_MOUSE3`.
    static func mouseKey(button: Int) -> Key {
        switch button {
        case 0: .mouse1
        case 1: .mouse2
        default: .mouse3
        }
    }
}
