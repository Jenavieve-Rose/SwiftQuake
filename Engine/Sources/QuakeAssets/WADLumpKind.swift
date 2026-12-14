// SPDX-License-Identifier: GPL-2.0-or-later
// Type codes from id Software's WinQuake wad.h (TYP_*).

/// What a `WAD2` lump holds, from its directory entry's type byte.
///
/// The raw values are WinQuake's `TYP_*` codes. ``WADArchive`` fails to load an archive that has a lump
/// with any other code. Only ``picture`` and ``mipTexture`` lumps are read by the game today.
///
/// ```swift
/// let pictures = wad.lumps.filter { $0.kind == .picture }
/// ```
public enum WADLumpKind: UInt8, Sendable, CaseIterable {
    /// An entry with no type (`TYP_NONE`).
    case none = 0

    /// A label entry (`TYP_LABEL`).
    case label = 1

    /// A colour palette (`TYP_PALETTE`).
    case palette = 64

    /// A texture in Quake's own format (`TYP_QTEX`).
    case quakeTexture = 65

    /// A width-and-height-prefixed picture (`qpic_t`), used by the status bar and menus.
    case picture = 66

    /// A sound (`TYP_SOUND`).
    case sound = 67

    /// A mip texture.
    ///
    /// The retail `conchars` font is stored under this type as 128 × 128 raw pixels.
    case mipTexture = 68
}
