// SPDX-License-Identifier: GPL-2.0-or-later
// Ownership follows id Software's WinQuake pr_edict.c (pr_strings, ED_NewString) and
// pr_cmds.c (pr_string_temp).
import QuakeFoundation

/// The VM's text: the program's string pool followed by strings created while the game runs.
///
/// A `StringReference` is a byte offset into this table and stays valid for the table's life.
/// The table is owned by one `VirtualMachine`; the pool part is never changed, strings added by
/// the engine are appended, and the one shared temporary buffer is overwritten in place.
/// Text is 8-bit Quake text: each byte maps to one Unicode scalar, so nothing is lost.
///
/// Every string is stored as bytes followed by a zero terminator, as in C. The table never removes a
/// string, so references never dangle; a level's strings are released with the machine that owns them.
///
/// ```swift
/// var strings = StringTable(pool: program.stringPool)
/// let name = strings.allocate("Ogre")
/// let text = try strings.string(name)  // "Ogre"
/// ```
public struct StringTable: Sendable {
    /// The size in bytes of the shared temporary string, terminator included.
    ///
    /// WinQuake's `ftos` and `vtos` write into one static 128-byte buffer (`pr_string_temp`).
    public static let temporaryCapacity = 128

    /// The string pool followed by every string added since.
    private var storage: [UInt8]

    /// The offset of the shared temporary string in ``storage``, or `nil` until the first call to
    /// ``setTemporary(_:)``.
    private var temporaryOffset: Int?

    /// Creates a table that starts with the program's string pool.
    ///
    /// - Parameter pool: The program's string pool, which starts with the empty string at offset 0.
    init(pool: [UInt8]) {
        storage = pool
    }

    /// Returns the bytes of a string, without its terminator.
    ///
    /// - Parameter reference: The string's offset in the table.
    /// - Returns: The bytes from the offset up to, not including, the first zero byte or the end of the table.
    /// - Throws: ``VirtualMachineError/Fault/invalidString(_:)`` when the offset is outside the table.
    public func bytes(of reference: StringReference) throws(VirtualMachineError.Fault) -> ArraySlice<UInt8> {
        guard storage.indices.contains(reference.offset) else { throw .invalidString(reference.offset) }
        let tail = storage[reference.offset...]
        return tail.prefix { $0 != 0 }
    }

    /// Returns a string as Swift text.
    ///
    /// Each byte becomes the Unicode scalar with the same value (see ``bytes(of:)``).
    ///
    /// - Parameter reference: The string's offset in the table.
    /// - Returns: The text, without its terminator.
    /// - Throws: ``VirtualMachineError/Fault/invalidString(_:)`` when the offset is outside the table.
    public func string(_ reference: StringReference) throws(VirtualMachineError.Fault) -> String {
        NetworkMessage.text(from: try bytes(of: reference))
    }

    /// Returns `true` if the string is empty; otherwise, `false`.
    ///
    /// Like `!pr_strings[s]` in C, but an invalid offset is a fault.
    ///
    /// - Parameter reference: The string's offset in the table.
    /// - Returns: Whether the byte at the offset is the terminator.
    /// - Throws: ``VirtualMachineError/Fault/invalidString(_:)`` when the offset is outside the table.
    public func isEmpty(_ reference: StringReference) throws(VirtualMachineError.Fault) -> Bool {
        guard storage.indices.contains(reference.offset) else { throw .invalidString(reference.offset) }
        return storage[reference.offset] == 0
    }

    /// Stores a new string and returns its handle.
    ///
    /// Like WinQuake's `ED_NewString`, every call gets its own storage, so even an empty string gets a
    /// nonzero handle. A scalar above 255 can't be stored and becomes `?`.
    ///
    /// - Parameter text: The text to store.
    /// - Returns: A reference to the new string.
    public mutating func allocate(_ text: String) -> StringReference {
        allocate(bytes: Self.encode(text))
    }

    /// Stores a new string made of raw bytes and returns its handle.
    ///
    /// The bytes are copied and a terminator is added. They should not contain a zero byte, which would end
    /// the string early.
    ///
    /// - Parameter bytes: The 8-bit Quake text to store, without a terminator.
    /// - Returns: A reference to the new string.
    public mutating func allocate(bytes: some Sequence<UInt8>) -> StringReference {
        let reference = StringReference(offset: storage.count)
        storage.append(contentsOf: bytes)
        storage.append(0)
        return reference
    }

    /// Overwrites the shared temporary string and returns its handle, which never changes.
    ///
    /// This is the buffer behind QuakeC's `ftos` and `vtos`, so a result is valid only until the next call.
    /// Text longer than ``temporaryCapacity`` less one byte is cut off.
    ///
    /// - Parameter text: The text to store.
    /// - Returns: A reference to the temporary string, the same every time.
    public mutating func setTemporary(_ text: String) -> StringReference {
        let offset: Int
        if let temporaryOffset {
            offset = temporaryOffset
        } else {
            offset = storage.count
            storage.append(contentsOf: repeatElement(0, count: Self.temporaryCapacity))
            temporaryOffset = offset
        }
        let encoded = Self.encode(text).prefix(Self.temporaryCapacity - 1) + [0]
        storage.replaceSubrange(offset..<offset + encoded.count, with: encoded)
        return StringReference(offset: offset)
    }

    /// Compares two strings byte by byte as C's `strcmp` does on Apple silicon: the difference
    /// of the first unequal bytes, read as unsigned, or zero.
    ///
    /// - Parameters:
    ///   - first: The string on the left of the comparison.
    ///   - second: The string on the right of the comparison.
    /// - Returns: Zero if the strings are equal; otherwise, the first string's byte minus the second's at the
    ///   first position that differs, with a missing byte counting as zero.
    /// - Throws: ``VirtualMachineError/Fault/invalidString(_:)`` when either offset is outside the table.
    func compare(_ first: StringReference, _ second: StringReference) throws(VirtualMachineError.Fault) -> Int {
        let left = try bytes(of: first)
        let right = try bytes(of: second)
        var leftIndex = left.startIndex
        var rightIndex = right.startIndex
        while true {
            let leftByte = leftIndex < left.endIndex ? left[leftIndex] : 0
            let rightByte = rightIndex < right.endIndex ? right[rightIndex] : 0
            if leftByte != rightByte || leftByte == 0 { return Int(leftByte) - Int(rightByte) }
            leftIndex += 1
            rightIndex += 1
        }
    }

    /// Returns text as 8-bit Quake text; a scalar above 255 cannot be stored and becomes `?`.
    ///
    /// - Parameter text: The text to encode.
    /// - Returns: One byte for each Unicode scalar.
    private static func encode(_ text: String) -> [UInt8] {
        text.unicodeScalars.map { $0.value <= 0xff ? UInt8($0.value) : UInt8(ascii: "?") }
    }
}
