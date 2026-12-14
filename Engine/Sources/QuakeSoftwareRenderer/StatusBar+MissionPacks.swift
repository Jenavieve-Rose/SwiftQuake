// SPDX-License-Identifier: GPL-2.0-or-later
// The mission packs' parts of id Software's WinQuake sbar.c: Sbar_Init's `hsb_` and `rsb_` pictures, the
// MED (*Hipnotic*) and PGM (*Rogue*) blocks of Sbar_DrawInventory, Sbar_DrawFace and Sbar_Draw, and the `HIT_`
// and `RIT_` bits of quakedef.h.
import QuakeAssets
import QuakeClient
import QuakeFoundation

/// *Hipnotic*'s and *Rogue*'s inventory bits.
///
/// The mission packs reuse and move bits of the item flags that the original game gives to other things, so
/// the status bar reads them through these constants when ``StatusBar/hud`` names a pack. The bit
/// positions follow the `HIT_` and `RIT_` defines of `quakedef.h`.
///
/// ```swift
/// let ownsProximityGun = hud.items.rawValue & PackBit.proximityGun != 0
/// ```
enum PackBit {
    /// The bit positions of *Hipnotic*'s weapons, in picture order (`hipweapons`): the laser cannon,
    /// Mjolnir, the grenade launcher and the proximity gun.
    static let hipnoticWeapons = [23, 7, 4, 16]

    /// The proximity gun's bit, `1 << 16`.
    static let proximityGun: UInt32 = 1 << 16

    /// The grenade launcher's bit (`IT_GRENADE_LAUNCHER`, which is 16).
    static let grenadeLauncher: UInt32 = 16

    /// `RIT_LAVA_NAILGUN`: the first of *Rogue*'s five powered-up weapons.
    static let lavaNailgun = 4096

    /// *Rogue*'s green, yellow and red armour bits, in that order, which it moved up from the original ones.
    static let rogueArmor: [3 of UInt32] = [1 << 23, 1 << 24, 1 << 25]
}

extension StatusBar {
    /// Sbar_Init's `hsb_weapons` columns: the laser cannon, Mjolnir, and the three grenade launcher pictures.
    private static let hipnoticWeaponNames = ["laser", "mjolnir", "gren_prox", "prox_gren", "prox"]
    /// `rsb_weapons`: the powered-up weapon in hand replaces the plain one's picture.
    private static let roguePoweredWeapons = ["r_lava", "r_superlava", "r_gren", "r_multirock", "r_plasma"]

    /// The pack items drawn at x 288 on the inventory: their first item bit and pictures.
    ///
    /// *Hipnotic* tests bits 24 and 25, one below its `HIT_WETSUIT` and `HIT_EMPATHY_SHIELDS`, as WinQuake
    /// does.
    static let packItems: [MissionPack?: (Int, [String])] = [
        .hipnotic: (24, ["sb_wsuit", "sb_eshld"]), .rogue: (29, ["r_shield1", "r_agrav1"]),
    ]

    /// Returns the picture-name prefix for a weapon's row: owned, in hand or a pickup flash frame.
    ///
    /// The row follows the `sb_weapons` and `hsb_weapons` pictures: 0 owned, 1 in hand, 2 to 6 the pickup
    /// flash.
    ///
    /// ```swift
    /// StatusBar.weaponPrefix(0)  // "inv_"
    /// StatusBar.weaponPrefix(1)  // "inv2_"
    /// StatusBar.weaponPrefix(3)  // "inva2_"
    /// ```
    ///
    /// - Parameter flash: The row, from 0 to 6.
    /// - Returns: `"inv_"` for 0, `"inv2_"` for 1, otherwise `"inva"` and `flash - 1` followed by an underscore.
    static func weaponPrefix(_ flash: Int) -> String {
        flash == 0 ? "inv_" : flash == 1 ? "inv2_" : "inva\(flash - 1)_"
    }

    /// The inventory bar: *Rogue* swaps it for one of its own, telling which ammunition the weapon in hand uses.
    var inventoryBarPicture: String {
        guard hud.missionPack == .rogue else { return "ibar" }
        return hud.stats[.activeWeapon] >= PackBit.lavaNailgun ? "r_invbar1" : "r_invbar2"
    }

    /// The armour picture; *Rogue* moved the armour bits up.
    var armorPicture: String? {
        let items = hud.items.rawValue
        let bits = hud.missionPack == .rogue ? PackBit.rogueArmor : InventoryBit.armor
        return [(2, "sb_armor3"), (1, "sb_armor2"), (0, "sb_armor1")].first { items & bits[$0.0] != 0 }?.1
    }

    /// The ammunition picture beside the count.
    ///
    /// *Rogue* moved the bits and added three kinds; WinQuake's `rsb_ammo` shows the plasma cells with
    /// `r_ammomulti` and the multi-rockets with `r_ammoplasma`.
    var ammoPicture: String? {
        let items = hud.items.rawValue
        let pictures: [(UInt32, String)] =
            hud.missionPack == .rogue
            ? [
                (128, "sb_shells"), (256, "sb_nails"), (512, "sb_rocket"), (1024, "sb_cells"),
                (1 << 26, "r_ammolava"), (1 << 27, "r_ammomulti"), (1 << 28, "r_ammoplasma"),
            ]
            : [
                (InventoryBit.shells, "sb_shells"), (InventoryBit.nails, "sb_nails"),
                (InventoryBit.rockets, "sb_rocket"), (InventoryBit.cells, "sb_cells"),
            ]
        return pictures.first { items & $0.0 != 0 }?.1
    }

    /// Returns a weapon's picture row: flashing for a second after pickup, then lit while in hand.
    ///
    /// - Parameter bit: The weapon's bit position in the item flags.
    /// - Returns: A row for ``weaponPrefix(_:)``: 2 to 6 while the pickup flash lasts, then 1 if the weapon is
    ///   in hand or 0 if it isn't.
    func weaponFlash(bit: Int) -> Int {
        let pickup = hud.itemPickupTimes.indices.contains(bit) ? hud.itemPickupTimes[bit] : 0
        let flash = Int(Int32(saturating: (hud.time - pickup) * 10))
        guard flash >= 10 else { return flash % 5 + 2 }
        return hud.stats[.activeWeapon] == Int(Int32(bitPattern: 1 << UInt32(bit))) ? 1 : 0
    }

    /// Draws *Hipnotic*'s weapons (MED).
    ///
    /// The grenade launcher's slot shows the proximity gun as well when both are owned, and whichever is
    /// flashing wins it.
    ///
    /// - Parameter screen: The canvas to draw on.
    func drawHipnoticWeapons(into screen: inout IndexedFramebuffer) {
        let items = hud.items.rawValue
        var grenadeFlashing = false
        for (index, bit) in PackBit.hipnoticWeapons.enumerated() where items & (1 << UInt32(bit)) != 0 {
            let flash = weaponFlash(bit: bit)
            let prefix = Self.weaponPrefix(flash)
            switch index {
            case 2:
                if items & PackBit.proximityGun != 0, flash != 0 {
                    grenadeFlashing = true
                    drawPicture(prefix + Self.hipnoticWeaponNames[2], x: 96, y: -16, into: &screen)
                }
            case 3:
                if items & PackBit.grenadeLauncher != 0 {
                    if !grenadeFlashing {
                        let row = flash != 0 ? prefix : Self.weaponPrefix(0)
                        drawPicture(row + Self.hipnoticWeaponNames[3], x: 96, y: -16, into: &screen)
                    }
                } else {
                    drawPicture(prefix + Self.hipnoticWeaponNames[4], x: 96, y: -16, into: &screen)
                }
            default:
                drawPicture(prefix + Self.hipnoticWeaponNames[index], x: 176 + index * 24, y: -16, into: &screen)
            }
        }
    }

    /// Draws *Rogue*'s powered-up weapon in hand over its plain counterpart (PGM).
    ///
    /// - Parameter screen: The canvas to draw on.
    func drawRoguePoweredWeapon(into screen: inout IndexedFramebuffer) {
        let active = hud.stats[.activeWeapon]
        guard active >= PackBit.lavaNailgun else { return }
        for (index, name) in Self.roguePoweredWeapons.enumerated() where active == PackBit.lavaNailgun << index {
            drawPicture(name, x: (index + 2) * 24, y: -16, into: &screen)
        }
    }

    /// A Boolean value that indicates whether the team colours and the player's frags take the place of the
    /// face.
    ///
    /// *Rogue* does this in team games: `teamplay` 4 to 6 and more than one player.
    var showsTeamBorder: Bool {
        hud.missionPack == .rogue && hud.scores.count != 1 && hud.teamPlay > 3 && hud.teamPlay < 7
    }

    /// Draws the team border in place of the face: the player's shirt and trouser colours and frags.
    ///
    /// Nothing is drawn if the view's player has no score row.
    ///
    /// - Parameter screen: The canvas to draw on.
    func drawTeamBorder(into screen: inout IndexedFramebuffer) {
        guard hud.scores.indices.contains(hud.viewEntity - 1) else { return }
        let score = hud.scores[hud.viewEntity - 1]
        let top = Self.swatch(score.colors & 0xF0)
        let bottom = Self.swatch((score.colors & 15) << 4)
        drawPicture("r_teambord", x: 112, y: 0, into: &screen)
        screen.fill(x: left + 113, y: screenHeight - Self.height + 3, width: 22, height: 9, color: top)
        screen.fill(x: left + 113, y: screenHeight - Self.height + 12, width: 22, height: 9, color: bottom)
        let frags = Self.fragText(score.frags)
        for (offset, character) in frags.prefix(3).enumerated() {
            let x = 109 + 7 * offset
            if top == 8 {
                if character != UInt8(ascii: " ") {
                    drawCharacter(UInt8(truncatingIfNeeded: 18 + Int(character) - 48), x: x, y: 3, into: &screen)
                }
            } else {
                drawCharacter(character, x: x, y: 3, into: &screen)
            }
        }
    }
}
