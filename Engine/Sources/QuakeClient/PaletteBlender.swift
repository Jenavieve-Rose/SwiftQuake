// SPDX-License-Identifier: GPL-2.0-or-later
// Tints follow id Software's WinQuake view.c (V_SetContentsColor, V_CalcPowerupCshift, V_UpdatePalette,
// V_BonusFlash_f, V_cshift_f).
import QuakeAssets
import QuakeFoundation

/// Blends the four palette tints over the base palette, rebuilding it only when a tint changes.
///
/// The client keeps one `ColorShift` for each ``ColorShiftChannel`` in its state: the contents of the leaf
/// the camera is in, the damage flash, the pickup flash and the powerup the player carries. The view
/// calculator owns a blender and calls ``update(shifts:contents:items:delta:base:)`` once a frame. The
/// blender sets the contents and powerup tints from the world, fades the damage and bonus tints, and
/// returns the palette that the renderers use for the frame. The rebuild is the work of `V_UpdatePalette`,
/// and it is skipped for a frame in which no tint changed.
///
/// ```swift
/// let palette = blender.update(
///     shifts: &state.colorShifts, contents: leaf.contents, items: state.items, delta: 0.014,
///     base: assets.palette)
/// ```
struct PaletteBlender: Sendable {
    /// The tint under water (`V_SetContentsColor`).
    static let water = ColorShift(color: SIMD3(130, 80, 50), percent: 128)
    /// The tint in slime (`V_SetContentsColor`).
    static let slime = ColorShift(color: SIMD3(0, 25, 5), percent: 150)
    /// The tint in lava (`V_SetContentsColor`).
    static let lava = ColorShift(color: SIMD3(255, 80, 0), percent: 150)
    /// The bonus flash the `bf` command starts when an item is picked up.
    static let bonusFlash = ColorShift(color: SIMD3(215, 186, 69), percent: 50)
    /// The tints of the powerups, in priority order (`V_CalcPowerupCshift`).
    ///
    /// The first powerup the player carries sets the tint. The quad is blue, the suit green, invisibility
    /// grey and invulnerability yellow.
    static let powerups: [(ItemFlags, ColorShift)] = [
        (.quad, ColorShift(color: SIMD3(0, 0, 255), percent: 30)),
        (.suit, ColorShift(color: SIMD3(0, 255, 0), percent: 20)),
        (.invisibility, ColorShift(color: SIMD3(100, 100, 100), percent: 100)),
        (.invulnerability, ColorShift(color: SIMD3(255, 255, 0), percent: 30)),
    ]

    /// The tint in open air, which `v_cshift` can change.
    private(set) var emptyShift = ColorShift(color: SIMD3(130, 80, 50), percent: 0)
    /// The four tints as they were when the palette was last built, to tell whether any has changed.
    private var previousShifts = [ColorShift](repeating: .none, count: ColorShiftChannel.allCases.count)
    /// The blended palette as 256 RGB triples, 768 bytes; empty until the first frame.
    private(set) var colors: [UInt8] = []

    /// Forgets the tints the palette was last built from.
    ///
    /// The next ``update(shifts:contents:items:delta:base:)`` compares the tints with none at all, so a
    /// tint left over from the last level rebuilds the palette.
    mutating func levelStarted() {
        previousShifts = Array(repeating: .none, count: ColorShiftChannel.allCases.count)
    }

    /// Sets the open-air tint from the words of a `v_cshift` command (`V_cshift_f`).
    ///
    /// ```swift
    /// blender.setEmptyShift(words: ["255", "0", "0", "64"])  // A red tint at 64 out of 256.
    /// ```
    ///
    /// - Parameter words: The command's arguments: red, green, blue and percent. A word that is missing is
    ///   0, and a word that isn't a number counts as the integer it starts with.
    mutating func setEmptyShift(words: ArraySlice<String>) {
        let values = words.map { QuakeNumber.leadingInteger(of: $0) }
        func value(_ index: Int) -> Int { values.indices.contains(index) ? values[index] : 0 }
        emptyShift = ColorShift(color: SIMD3(value(0), value(1), value(2)), percent: value(3))
    }

    /// Updates the tints for this frame and returns the blended palette (`V_UpdatePalette`).
    ///
    /// The contents tint comes from `contents`: ``emptyShift`` in open air or solid, then lava, slime or
    /// water. The powerup tint comes from the first powerup in ``powerups`` that `items` holds, or keeps its
    /// colour at 0 percent when there is none. The palette is rebuilt when any of the four tints differs
    /// from the tints of the frame before (compared before the damage and bonus tints fade), or when no
    /// palette has been built yet. The damage and bonus tints fade by 150 and 100 percent a second, and the
    /// palette is built from the faded values.
    ///
    /// - Parameters:
    ///   - shifts: The client's four tints, indexed by ``ColorShiftChannel``. The contents and powerup
    ///     tints are replaced, and the damage and bonus tints are faded.
    ///   - contents: What fills the leaf the camera is in.
    ///   - items: The player's inventory bits, which pick the powerup tint.
    ///   - delta: The length of the host frame, in seconds.
    ///   - base: The level's palette, which the tints are blended over.
    /// - Returns: The palette as 256 RGB triples, 768 bytes.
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

    /// Returns `base` with every tint of `shifts` blended over it.
    ///
    /// Each tint moves a colour channel toward the tint's colour by `percent` out of 256, rounding down, one
    /// tint after the other, as `V_UpdatePalette` does.
    ///
    /// - Parameters:
    ///   - base: The palette to start from.
    ///   - shifts: The tints to blend, in order.
    /// - Returns: 256 RGB triples, 768 bytes, each channel clamped to 0...255.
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
