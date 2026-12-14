// SPDX-License-Identifier: GPL-2.0-or-later
// Type numbering follows id Software's WinQuake pr_comp.h (etype_t).

/// The type of a QuakeC global or entity field, as recorded in the program's definitions.
///
/// The raw value is the type number a definition stores in `progs.dat`, in the order of WinQuake's
/// `etype_t`. The high bit of a stored type is a flag for saved globals and isn't part of this value.
/// Every type takes one 32-bit word except ``vector``, which takes three.
///
/// ```swift
/// let type = QuakeCType(rawValue: 3)  // .vector
/// let words = type?.wordCount  // 3
/// ```
public enum QuakeCType: UInt16, Sendable {
    /// No value; the type of a function that returns nothing.
    case void

    /// A handle to text in the string table, as a ``StringReference``.
    case string

    /// A 32-bit floating-point number.
    case float

    /// Three floats: x, y and z.
    case vector

    /// A reference to an entity, as an ``EntityID``.
    case entity

    /// A reference to an entity field, as a ``FieldReference``.
    case field

    /// A reference to a function, as a ``FunctionReference``.
    case function

    /// A pointer to an entity field, produced by the ``Opcode/address`` instruction.
    case pointer

    /// A type `etype_t` doesn't have, which newer compilers write in definitions that describe their own data.
    ///
    /// The 2021 remaster's `dopa`, `mg1` and `mg3` programs have such globals. WinQuake never checks a
    /// definition's type when it loads a program, and leaves these globals out of saved games. The raw value is
    /// this engine's own, the largest that fits beside the saved-game flag; every unknown type number decodes
    /// as this case.
    case unknown = 0x7fff

    /// How many 32-bit words a value of this type occupies.
    public var wordCount: Int { self == .vector ? 3 : 1 }
}
