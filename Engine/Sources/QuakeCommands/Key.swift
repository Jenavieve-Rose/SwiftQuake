// SPDX-License-Identifier: GPL-2.0-or-later
// Key numbers and names follow id Software's WinQuake keys.h and keys.c (keynames, keyshift).

/// One of WinQuake's 256 key numbers.
///
/// Printable keys use their lower-case ASCII code, so `w` is 119. The keys that have no character
/// (arrows, function keys, mouse buttons and so on) use the numbers in `keys.h`, which are all 127 or
/// higher, apart from tab, enter, escape and space. Keys convert to and from the names that `bind`
/// and `unbind` accept (see ``init(name:)`` and ``name``), and ``KeyBindings`` stores one command
/// for each key.
///
/// ```swift
/// let forward = Key(name: "w")
/// let fire = Key.mouse1
/// let capital = Key(number: UInt8(ascii: "q")).shifted   // The key for `Q`.
/// ```
public struct Key: Sendable, Hashable, Comparable {
    /// The number of key numbers WinQuake has: every value of ``number``.
    public static let count = 256

    /// The key's number, from 0 to 255.
    public let number: UInt8

    /// Creates the key with the given number.
    ///
    /// - Parameter number: The key number. Any value is accepted, including numbers that have no name.
    public init(number: UInt8) {
        self.number = number
    }

    public static func < (lhs: Key, rhs: Key) -> Bool { lhs.number < rhs.number }

    /// Tab, key number 9.
    public static let tab = Key(number: 9)

    /// Enter, key number 13.
    public static let enter = Key(number: 13)

    /// Escape, key number 27.
    public static let escape = Key(number: 27)

    /// The space bar, key number 32.
    public static let space = Key(number: 32)

    /// Backspace, key number 127.
    public static let backspace = Key(number: 127)

    /// The up arrow, key number 128.
    public static let upArrow = Key(number: 128)

    /// The down arrow, key number 129.
    public static let downArrow = Key(number: 129)

    /// The left arrow, key number 130.
    public static let leftArrow = Key(number: 130)

    /// The right arrow, key number 131.
    public static let rightArrow = Key(number: 131)

    /// Alt, key number 132.
    public static let alt = Key(number: 132)

    /// Control, key number 133.
    public static let control = Key(number: 133)

    /// Shift, key number 134.
    public static let shift = Key(number: 134)

    /// Insert, key number 147.
    public static let insert = Key(number: 147)

    /// Delete, key number 148.
    public static let delete = Key(number: 148)

    /// Page Down, key number 149.
    public static let pageDown = Key(number: 149)

    /// Page Up, key number 150.
    public static let pageUp = Key(number: 150)

    /// Home, key number 151.
    public static let home = Key(number: 151)

    /// End, key number 152.
    public static let end = Key(number: 152)

    /// The first mouse button, the primary button, key number 200.
    public static let mouse1 = Key(number: 200)

    /// The second mouse button, key number 201.
    public static let mouse2 = Key(number: 201)

    /// The third mouse button, key number 202.
    public static let mouse3 = Key(number: 202)

    /// A scroll of the mouse wheel upwards, key number 239.
    public static let mouseWheelUp = Key(number: 239)

    /// A scroll of the mouse wheel downwards, key number 240.
    public static let mouseWheelDown = Key(number: 240)

    /// Pause, key number 255.
    public static let pause = Key(number: 255)

    /// Returns the key for a function key.
    ///
    /// F1 to F12 are numbers 135 to 146.
    ///
    /// ```swift
    /// Key.function(1)    // F1.
    /// Key.function(13)   // nil.
    /// ```
    ///
    /// - Parameter index: The function key's number, from 1 to 12.
    /// - Returns: The key, or `nil` when `index` is outside 1 to 12.
    public static func function(_ index: Int) -> Key? {
        (1...12).contains(index) ? Key(number: UInt8(134 + index)) : nil
    }

    /// A Boolean value that indicates whether the key is a mouse, joystick or auxiliary button.
    ///
    /// These are the keys numbered 200 and above. WinQuake reminds the player when one of them is
    /// pressed while it is unbound.
    public var isExternalButton: Bool { number >= Self.mouse1.number }

    /// Creates the key a name stands for, as `bind` reads it (`Key_StringToKeynum`).
    ///
    /// A single character is taken as it is, so `W` is a different key from `w`. Longer names are
    /// matched against the table of key names without regard to case.
    ///
    /// ```swift
    /// Key(name: "mouse1") == .mouse1   // true
    /// Key(name: "nosuchkey")           // nil
    /// ```
    ///
    /// - Parameter name: A single character, or a name such as `UPARROW`, `F5` or `MWHEELUP`.
    public init?(name: String) {
        let bytes = Array(name.utf8)
        if bytes.count == 1 {
            self.init(number: bytes[0])
            return
        }
        let upperCased = name.uppercased()
        guard let entry = Self.names.first(where: { $0.name == upperCased }) else { return nil }
        self = entry.key
    }

    /// The name WinQuake prints for this key (`Key_KeynumToString`).
    ///
    /// A printable character is its own name. Other keys use the names in `keys.c`, such as `UPARROW`,
    /// and a key with no name gives `<UNKNOWN KEYNUM>`.
    public var name: String {
        if (33..<127).contains(number) { return String(UnicodeScalar(number)) }
        return Self.names.first { $0.key == self }?.name ?? "<UNKNOWN KEYNUM>"
    }

    /// The key that the same press reports while Shift is held, as WinQuake's `keyshift` table has it.
    ///
    /// A letter becomes its capital and a punctuation key becomes its shifted character, so `1` becomes
    /// `!`. A key with no shifted form is its own result. A key release also ends a `+button` bound to
    /// the shifted key.
    public var shifted: Key {
        switch number {
        case UInt8(ascii: "a")...UInt8(ascii: "z"): return Key(number: number - 32)
        default:
            guard let index = Self.unshiftedCharacters.firstIndex(of: number) else { return self }
            return Key(number: Self.shiftedCharacters[index])
        }
    }

    /// The punctuation and digit keys that have a shifted form, as a US keyboard lays them out.
    ///
    /// Each character's shifted form is at the same position in ``shiftedCharacters``.
    private static let unshiftedCharacters = Array("1234567890-=,./;'[]`\\".utf8)
    /// The shifted form of each character in ``unshiftedCharacters``, in the same order.
    private static let shiftedCharacters = Array("!@#$%^&*()_+<>?:\"{}~|".utf8)

    /// The key names in `keys.c`, in its order.
    ///
    /// Single printable characters are not listed.
    ///
    /// ``init(name:)`` searches this table by name and ``name`` searches it by key. It also holds the
    /// function keys `F1` to `F12`, the joystick buttons `JOY1` to `JOY4`, the auxiliary buttons `AUX1`
    /// to `AUX32` and `SEMICOLON`.
    static let names: [(name: String, key: Key)] = {
        var table: [(String, Key)] = [
            ("TAB", tab), ("ENTER", enter), ("ESCAPE", escape), ("SPACE", space), ("BACKSPACE", backspace),
            ("UPARROW", upArrow), ("DOWNARROW", downArrow), ("LEFTARROW", leftArrow), ("RIGHTARROW", rightArrow),
            ("ALT", alt), ("CTRL", control), ("SHIFT", shift),
        ]
        table += (1...12).map { ("F\($0)", Key(number: UInt8(134 + $0))) }
        table += [
            ("INS", insert), ("DEL", delete), ("PGDN", pageDown), ("PGUP", pageUp), ("HOME", home), ("END", end),
            ("MOUSE1", mouse1), ("MOUSE2", mouse2), ("MOUSE3", mouse3),
        ]
        table += (1...4).map { ("JOY\($0)", Key(number: UInt8(202 + $0))) }
        table += (1...32).map { ("AUX\($0)", Key(number: UInt8(206 + $0))) }
        table += [
            ("PAUSE", pause), ("MWHEELUP", mouseWheelUp), ("MWHEELDOWN", mouseWheelDown),
            // A raw semicolon would end the command, so the key has a name.
            ("SEMICOLON", Key(number: UInt8(ascii: ";"))),
        ]
        return table
    }()
}
