// SPDX-License-Identifier: GPL-2.0-or-later
// Type numbering follows id Software's WinQuake pr_comp.h (etype_t).

/// The type of a QuakeC global or entity field, as recorded in the program's definitions.
public enum QuakeCType: UInt16, Sendable {
    case void, string, float, vector, entity, field, function, pointer

    /// How many 32-bit words a value of this type occupies.
    public var wordCount: Int { self == .vector ? 3 : 1 }
}
