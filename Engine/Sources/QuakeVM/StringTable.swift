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
public struct StringTable: Sendable {
    /// WinQuake's `ftos` and `vtos` write into one static 128-byte buffer.
    public static let temporaryCapacity = 128

    private var storage: [UInt8]
    private var temporaryOffset: Int?

    init(pool: [UInt8]) {
        storage = pool
    }

    /// The bytes of a string, without its terminator.
    public func bytes(of reference: StringReference) throws(VirtualMachineError.Fault) -> ArraySlice<UInt8> {
        guard storage.indices.contains(reference.offset) else { throw .invalidString(reference.offset) }
        let tail = storage[reference.offset...]
        return tail.prefix { $0 != 0 }
    }

    public func string(_ reference: StringReference) throws(VirtualMachineError.Fault) -> String {
        NetworkMessage.text(from: try bytes(of: reference))
    }

    /// Whether the string is empty. Like `!pr_strings[s]` in C, but an invalid offset is a fault.
    public func isEmpty(_ reference: StringReference) throws(VirtualMachineError.Fault) -> Bool {
        guard storage.indices.contains(reference.offset) else { throw .invalidString(reference.offset) }
        return storage[reference.offset] == 0
    }

    /// Stores a new string. Like WinQuake's `ED_NewString`, every call gets its own storage,
    /// so even an empty string gets a nonzero handle.
    public mutating func allocate(_ text: String) -> StringReference {
        allocate(bytes: Self.encode(text))
    }

    public mutating func allocate(bytes: some Sequence<UInt8>) -> StringReference {
        let reference = StringReference(offset: storage.count)
        storage.append(contentsOf: bytes)
        storage.append(0)
        return reference
    }

    /// Overwrites the shared temporary string and returns its handle, which never changes.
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

    /// Quake text is 8-bit; a scalar above 255 cannot be stored and becomes `?`.
    private static func encode(_ text: String) -> [UInt8] {
        text.unicodeScalars.map { $0.value <= 0xff ? UInt8($0.value) : UInt8(ascii: "?") }
    }
}
