// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake view.c (BuildGammaTable, and V_UpdatePalette's last step).
import Foundation

/// The brightness setting's correction, applied to every palette entry as it is sent to the screen.
public enum GammaTable {
    /// BuildGammaTable: 1 leaves colours as they are; lower values brighten.
    public static func table(gamma: Float) -> [UInt8] {
        guard gamma != 1 else { return (0...255).map { UInt8($0) } }
        return (0...255).map { index in
            let corrected = Int(255 * pow((Double(index) + 0.5) / 255.5, Double(gamma)) + 0.5)
            return UInt8(min(max(corrected, 0), 255))
        }
    }

    /// The palette's red, green and blue bytes, each passed through the table.
    public static func apply(gamma: Float, to palette: [UInt8]) -> [UInt8] {
        guard gamma != 1 else { return palette }
        let table = table(gamma: gamma)
        return palette.map { table[Int($0)] }
    }
}
