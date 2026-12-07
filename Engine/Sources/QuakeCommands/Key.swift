// SPDX-License-Identifier: GPL-2.0-or-later
// Key numbers and names follow id Software's WinQuake keys.h and keys.c (keynames, keyshift).

/// One of WinQuake's 256 key numbers. Printable keys use their lower-case ASCII code.
public struct Key: Sendable, Hashable, Comparable {
    public static let count = 256

    public let number: UInt8

    public init(number: UInt8) {
        self.number = number
    }

    public static func < (lhs: Key, rhs: Key) -> Bool { lhs.number < rhs.number }

    public static let tab = Key(number: 9)
    public static let enter = Key(number: 13)
    public static let escape = Key(number: 27)
    public static let space = Key(number: 32)
    public static let backspace = Key(number: 127)
    public static let upArrow = Key(number: 128)
    public static let downArrow = Key(number: 129)
    public static let leftArrow = Key(number: 130)
    public static let rightArrow = Key(number: 131)
    public static let alt = Key(number: 132)
    public static let control = Key(number: 133)
    public static let shift = Key(number: 134)
    public static let insert = Key(number: 147)
    public static let delete = Key(number: 148)
    public static let pageDown = Key(number: 149)
    public static let pageUp = Key(number: 150)
    public static let home = Key(number: 151)
    public static let end = Key(number: 152)
    public static let mouse1 = Key(number: 200)
    public static let mouse2 = Key(number: 201)
    public static let mouse3 = Key(number: 202)
    public static let mouseWheelUp = Key(number: 239)
    public static let mouseWheelDown = Key(number: 240)
    public static let pause = Key(number: 255)

    /// F1 to F12.
    public static func function(_ index: Int) -> Key? {
        (1...12).contains(index) ? Key(number: UInt8(134 + index)) : nil
    }

    /// The key for a printable character such as `w` or `!`, or `nil` outside ASCII.
    public static func character(_ character: Character) -> Key? {
        character.asciiValue.map { Key(number: $0) }
    }

    /// Mouse, joystick and auxiliary buttons: WinQuake reminds the player when one of these is unbound.
    public var isExternalButton: Bool { number >= Self.mouse1.number }

    /// Reads a key name as `bind` does (`Key_StringToKeynum`).
    ///
    /// A single character is taken as it is, so `W` is a different key from `w`. Longer names are
    /// matched against the table without regard to case.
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
    public var name: String {
        if (33..<127).contains(number) { return String(UnicodeScalar(number)) }
        return Self.names.first { $0.key == self }?.name ?? "<UNKNOWN KEYNUM>"
    }

    /// The key a shifted press reports: `1` becomes `!`, letters become capitals.
    /// A key release also ends a `+button` bound to the shifted key.
    public var shifted: Key {
        switch number {
        case UInt8(ascii: "a")...UInt8(ascii: "z"): return Key(number: number - 32)
        default:
            guard let index = Self.unshiftedCharacters.firstIndex(of: number) else { return self }
            return Key(number: Self.shiftedCharacters[index])
        }
    }

    private static let unshiftedCharacters = Array("1234567890-=,./;'[]`\\".utf8)
    private static let shiftedCharacters = Array("!@#$%^&*()_+<>?:\"{}~|".utf8)

    /// The key names in `keys.c`, in its order. Single printable characters are not listed.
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
