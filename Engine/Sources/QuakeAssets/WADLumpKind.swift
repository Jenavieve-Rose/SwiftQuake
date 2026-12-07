// SPDX-License-Identifier: GPL-2.0-or-later
// Type codes from id Software's WinQuake wad.h (TYP_*).

/// What a `WAD2` lump holds, from its directory entry's type byte.
public enum WADLumpKind: UInt8, Sendable, CaseIterable {
    case none = 0
    case label = 1
    case palette = 64
    case quakeTexture = 65
    /// A width-and-height-prefixed picture (`qpic_t`), used by the status bar and menus.
    case picture = 66
    case sound = 67
    /// A mip texture. The retail `conchars` font is stored under this type as 128 × 128 raw pixels.
    case mipTexture = 68
}
