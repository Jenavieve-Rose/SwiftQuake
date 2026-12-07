// SPDX-License-Identifier: GPL-2.0-or-later
// Tints follow id Software's WinQuake view.c (V_SetContentsColor, V_CalcPowerupCshift, V_UpdatePalette,
// V_BonusFlash_f, V_cshift_f).
import QuakeAssets
import QuakeFoundation

/// Blends the four palette tints over the base palette, rebuilding it only when a tint changes.
struct PaletteBlender: Sendable {
    static let water = ColorShift(color: SIMD3(130, 80, 50), percent: 128)
    static let slime = ColorShift(color: SIMD3(0, 25, 5), percent: 150)
    static let lava = ColorShift(color: SIMD3(255, 80, 0), percent: 150)
    /// The bonus flash the `bf` command starts when an item is picked up.
    static let bonusFlash = ColorShift(color: SIMD3(215, 186, 69), percent: 50)
    /// Powerup tints in priority order.
    static let powerups: [(ItemFlags, ColorShift)] = [
        (.quad, ColorShift(color: SIMD3(0, 0, 255), percent: 30)),
        (.suit, ColorShift(color: SIMD3(0, 255, 0), percent: 20)),
        (.invisibility, ColorShift(color: SIMD3(100, 100, 100), percent: 100)),
        (.invulnerability, ColorShift(color: SIMD3(255, 255, 0), percent: 30)),
    ]

    /// The tint in open air, which `v_cshift` can change.
    private(set) var emptyShift = ColorShift(color: SIMD3(130, 80, 50), percent: 0)
    private var previousShifts = [ColorShift](repeating: .none, count: ColorShiftChannel.allCases.count)
    /// RGB triples, 768 bytes; empty until the first frame.
    private(set) var colors: [UInt8] = []

    mutating func levelStarted() {
        previousShifts = Array(repeating: .none, count: ColorShiftChannel.allCases.count)
    }

    mutating func setEmptyShift(words: ArraySlice<String>) {
        let values = words.map { QuakeNumber.leadingInteger(of: $0) }
        func value(_ index: Int) -> Int { values.indices.contains(index) ? values[index] : 0 }
        emptyShift = ColorShift(color: SIMD3(value(0), value(1), value(2)), percent: value(3))
    }

    /// Updates the tints for this frame and returns the blended palette (`V_UpdatePalette`).
    mutating func update(
        shifts: inout [ColorShift], contents: BSPContents, items: ItemFlags, delta: Double, base: Palette
    ) -> [UInt8] {
        shifts[ColorShiftChannel.contents.rawValue] =
            switch contents {
            case .empty, .solid: emptyShift
            case .lava: Self.lava
            case .slime: Self.slime
            default: Self.water
            }
        shifts[ColorShiftChannel.powerup.rawValue] =
            Self.powerups.first { items.contains($0.0) }?.1
            ?? ColorShift(
                color: shifts[ColorShiftChannel.powerup.rawValue].color, percent: 0)
        let changed = shifts != previousShifts
        previousShifts = shifts
        // The damage and bonus flashes fade: `percent -= host_frametime * rate`, truncated to an integer.
        for (channel, rate) in [(ColorShiftChannel.damage, 150.0), (.bonus, 100.0)] {
            let faded = Int(Double(shifts[channel.rawValue].percent) - delta * rate)
            shifts[channel.rawValue].percent = max(0, faded)
        }
        if changed || colors.isEmpty { colors = Self.blend(base, with: shifts) }
        return colors
    }

    private static func blend(_ base: Palette, with shifts: [ColorShift]) -> [UInt8] {
        var blended: [UInt8] = []
        blended.reserveCapacity(Palette.colorCount * 3)
        for index in 0..<Palette.colorCount {
            var color = SIMD3<Int>(truncatingIfNeeded: base.colors[index])
            for shift in shifts {
                for channel in 0..<3 {
                    color[channel] += (shift.percent * (shift.color[channel] - color[channel])) >> 8
                }
            }
            for channel in 0..<3 { blended.append(UInt8(clamping: color[channel])) }
        }
        return blended
    }
}
