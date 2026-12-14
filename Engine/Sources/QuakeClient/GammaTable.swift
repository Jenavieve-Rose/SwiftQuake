// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake view.c (BuildGammaTable, and V_UpdatePalette's last step).
import Foundation

/// The brightness setting's correction, applied to every palette entry as it is sent to the screen.
///
/// WinQuake's `gamma` console variable brightens the picture by passing each red, green and blue byte of
/// the palette through a 256-entry table. A gamma of 1 leaves the colours as they are, and a lower value
/// brightens them. The type has no values: it is a namespace for the two functions that build the table
/// and apply it. The host applies it last, after the frame's tints are blended in.
///
/// ```swift
/// frame.palette = GammaTable.apply(gamma: gamma, to: frame.palette)
/// ```
public enum GammaTable {
    /// Returns the table that maps each colour byte to its corrected value for `gamma`.
    ///
    /// This is WinQuake's `BuildGammaTable`. Entry `i` is `255 * pow((i + 0.5) / 255.5, gamma) + 0.5`,
    /// cut to a whole number and kept within 0 to 255. A gamma of exactly 1 gives the table that changes
    /// nothing.
    ///
    /// ```swift
    /// let table = GammaTable.table(gamma: 1)  // [0, 1, 2, … 255]
    /// ```
    ///
    /// - Parameter gamma: The brightness setting. 1 leaves colours as they are; lower values brighten.
    /// - Returns: 256 bytes, indexed by the colour byte to correct.
    public static func table(gamma: Float) -> [UInt8] {
        guard gamma != 1 else { return (0...255).map { UInt8($0) } }
        return (0...255).map { index in
            let corrected = Int(255 * pow((Double(index) + 0.5) / 255.5, Double(gamma)) + 0.5)
            return UInt8(min(max(corrected, 0), 255))
        }
    }

    /// Returns `palette` with every byte passed through the table for `gamma`.
    ///
    /// This is the last step of WinQuake's `V_UpdatePalette`. A gamma of exactly 1 returns the palette
    /// unchanged without building a table.
    ///
    /// ```swift
    /// frame.palette = GammaTable.apply(gamma: gamma, to: frame.palette)
    /// ```
    ///
    /// - Parameters:
    ///   - gamma: The brightness setting. 1 leaves colours as they are; lower values brighten.
    ///   - palette: The colours to correct, as red, green and blue bytes one after another.
    /// - Returns: The corrected bytes, in the same order and of the same count as `palette`.
    public static func apply(gamma: Float, to palette: [UInt8]) -> [UInt8] {
        guard gamma != 1 else { return palette }
        let table = table(gamma: gamma)
        return palette.map { table[Int($0)] }
    }
}
