// SPDX-License-Identifier: GPL-2.0-or-later
// The modern HUD follows vkQuake's sbar.c (Sbar_DrawModern, Sbar_DrawSmallAmmoCounter) and draw.c's corner
// canvases (CANVAS_BOTTOMLEFT, CANVAS_BOTTOMRIGHT, CANVAS_TOPRIGHT, CANVAS_TOPLEFT): each group is laid out on a
// 320 by 200 area pinned to one corner of the screen. vkQuake's Sbar_DrawPic adds the bar's 24 rows to every y;
// the coordinates here include them. Only the Metal renderer offers it; the software renderer keeps WinQuake's bar.
import Foundation
import QuakeAssets
import QuakeClient
import QuakeFoundation

extension StatusBar {
    /// A 320 by 200 area pinned to a corner of the screen.
    ///
    /// Each group of the modern HUD is laid out inside one of these, with coordinates measured from the
    /// area's top left corner, so the group keeps its place whatever the screen size. A corner is made by
    /// ``bottomLeft``, ``bottomRight`` or ``topRight``.
    ///
    /// ```swift
    /// let corner = bottomLeft
    /// drawModernFace(at: Corner(x: corner.x + 20, y: corner.y + 159), into: &screen)
    /// ```
    private struct Corner {
        /// The canvas column of the area's left edge.
        let x: Int

        /// The canvas row of the area's top edge.
        let y: Int
    }

    /// The area pinned to the bottom left corner of the screen.
    private var bottomLeft: Corner { Corner(x: 0, y: screenHeight - 200) }

    /// The area pinned to the bottom right corner of the screen.
    private var bottomRight: Corner { Corner(x: screenWidth - 320, y: screenHeight - 200) }

    /// The area pinned to the top right corner of the screen.
    private var topRight: Corner { Corner(x: screenWidth - 320, y: 0) }

    /// Draws the modern HUD: health, armour and powerups at the bottom left, ammunition and keys at the
    /// bottom right, the weapons up the right edge and the frag list at the top left.
    ///
    /// Follows vkQuake's `Sbar_DrawModern` (`sbar.c`). A `lines` of 0 (viewsize 120) hides it; 24
    /// (viewsize 110) leaves out the powerups, the small ammunition counts and the weapons. A dead player
    /// sees the classic score bar instead.
    ///
    /// ```swift
    /// bar.drawModern(into: &framebuffer)
    /// ```
    ///
    /// - Parameter screen: The canvas to draw on.
    func drawModern(into screen: inout IndexedFramebuffer) {
        if hud.stats[.health] <= 0 {
            // The score bar at the bottom centre, as the classic bar shows it.
            let classic = StatusBar(
                pictures: pictures, hud: hud, lines: max(lines, 24), screenWidth: screenWidth,
                screenHeight: screenHeight, drawsBackgrounds: drawsBackgrounds)
            classic.drawPicture("scorebar", x: 0, y: 0, into: &screen)
            classic.drawSoloScoreboard(into: &screen)
            return
        }
        guard lines > 0 else { return }
        let showsDetail = lines > 24
        drawHealthAndArmor(showsPowerups: showsDetail, into: &screen)
        drawAmmunition(showsCounts: showsDetail, into: &screen)
        drawKeys(showsDetail: showsDetail, into: &screen)
        if showsDetail { drawWeaponColumn(into: &screen) }
        if hud.scores.count(where: { !$0.name.isEmpty }) > 1 { drawFragList(into: &screen) }
    }

    /// Draws the face, the health, the armour (or invulnerability) and, if asked, the powerups.
    ///
    /// - Parameters:
    ///   - showsPowerups: A Boolean value that selects drawing the ring, suit, quad and pack items as well.
    ///   - screen: The canvas to draw on.
    private func drawHealthAndArmor(showsPowerups: Bool, into screen: inout IndexedFramebuffer) {
        let corner = bottomLeft
        drawModernFace(at: Corner(x: corner.x + 20, y: corner.y + 159), into: &screen)
        let health = hud.stats[.health]
        drawModernNumber(health, x: corner.x + 45, y: corner.y + 159, alternate: health <= 25, into: &screen)
        let items = hud.items.rawValue
        var armorShown = false
        if hud.items.contains(.invulnerability) {
            drawModernNumber(666, x: corner.x + 45, y: corner.y + 134, alternate: true, into: &screen)
            drawModernPicture("disc", x: corner.x + 20, y: corner.y + 134, into: &screen)
            armorShown = true
        } else if hud.stats[.armor] > 0 {
            let armor = hud.stats[.armor]
            drawModernNumber(armor, x: corner.x + 45, y: corner.y + 134, alternate: armor <= 25, into: &screen)
            if let name = armorPicture { drawModernPicture(name, x: corner.x + 20, y: corner.y + 134, into: &screen) }
            armorShown = true
        }
        guard showsPowerups else { return }
        let y = corner.y + (armorShown ? 93 : 118) + 24
        var x = corner.x + 20
        for (index, name) in ["sb_invis", "sb_invuln", "sb_suit", "sb_quad"].enumerated()
        where items & (1 << UInt32(InventoryBit.firstItem + 2 + index)) != 0 {
            drawModernPicture(name, x: x, y: y, into: &screen)
            x += 17
        }
        if let (firstBit, names) = Self.packItems[hud.missionPack] {
            for (index, name) in names.enumerated() where items & (1 << UInt32(firstBit + index)) != 0 {
                drawModernPicture(name, x: x, y: y, into: &screen)
                x += 17
            }
        }
    }

    /// Draws the current ammunition and its icon and, if asked, the four ammunition counts.
    ///
    /// - Parameters:
    ///   - showsCounts: A Boolean value that selects drawing the small counts of shells, nails, rockets and
    ///     cells.
    ///   - screen: The canvas to draw on.
    private func drawAmmunition(showsCounts: Bool, into screen: inout IndexedFramebuffer) {
        let corner = bottomRight
        let ammo = hud.stats[.ammo]
        drawModernNumber(ammo, x: corner.x + 195, y: corner.y + 159, alternate: ammo <= 10, into: &screen)
        if let icon = ammoPicture { drawModernPicture(icon, x: corner.x + 280, y: corner.y + 159, into: &screen) }
        guard showsCounts else { return }
        // Two strips cut from the inventory bar's counter row, each behind two counts.
        if drawsBackgrounds, let bar = pictures.wadPicture(inventoryBarPicture) {
            for strip in 0..<2 {
                screen.drawStretchedPart(
                    bar, source: PixelRect(x: strip * 96, y: 0, width: 96, height: 10), x: corner.x + 200,
                    y: corner.y + 148 - 10 * strip, width: 104, height: 10)
            }
        }
        for index in 0..<4 {
            let value = min(max(hud.stats.values[ClientStat.shells.rawValue + index], 0), 999)
            let text = String(format: "%3i", Int32(value))
            let x = corner.x + 211 + 52 * (index & 1)
            let y = corner.y + 148 - 10 * (index >> 1)
            for (position, digit) in text.utf8.enumerated() where digit != UInt8(ascii: " ") {
                let glyph = UInt8(truncatingIfNeeded: 18 + Int(digit) - Int(UInt8(ascii: "0")))
                screen.drawCharacter(glyph, x: x + 8 * position, y: y, sheet: pictures.characters)
            }
        }
    }

    /// Draws the sigils, then the keys, right to left beside the ammunition.
    ///
    /// - Parameters:
    ///   - showsDetail: A Boolean value that selects the higher position used when the inventory is shown.
    ///   - screen: The canvas to draw on.
    private func drawKeys(showsDetail: Bool, into screen: inout IndexedFramebuffer) {
        let corner = bottomRight
        let y = corner.y + (showsDetail ? 97 : 118) + 24
        let items = hud.items.rawValue
        var offset = 0
        for index in stride(from: 3, through: 0, by: -1)
        where hud.missionPack == nil && items & (1 << UInt32(InventoryBit.firstSigil + index)) != 0 {
            drawModernPicture("sb_sigil\(index + 1)", x: corner.x + 296 - offset, y: y, into: &screen)
            offset += 8
        }
        for index in 0..<2 where items & (1 << UInt32(InventoryBit.firstItem + index)) != 0 {
            if offset != 0 { offset += 1 }
            if hud.missionPack == .hipnotic {
                // *Hipnotic*'s keys stack upward instead.
                drawModernPicture("sb_key\(index + 1)", x: corner.x + 288, y: y + 7 - offset, into: &screen)
                offset += 9
            } else {
                drawModernPicture("sb_key\(index + 1)", x: corner.x + 288 - offset, y: y, into: &screen)
                offset += 16
            }
        }
    }

    /// Draws the weapons up the right edge; the one in hand stands further out, the others hang off the edge.
    ///
    /// - Parameter screen: The canvas to draw on.
    private func drawWeaponColumn(into screen: inout IndexedFramebuffer) {
        let corner = topRight
        let items = hud.items.rawValue
        let activeWeapon = hud.stats[.activeWeapon]
        let names = ["shotgun", "sshotgun", "nailgun", "snailgun", "rlaunch", "srlaunch", "lightng"]
        var offset = 0
        func draw(_ name: String, standingOut active: Int) {
            if let image = pictures.wadPicture(name) {
                screen.drawClippedPicture(
                    image, x: corner.x + 304 - active, y: corner.y + 120 - offset + 24, masked: false)
            }
            offset += 16
        }
        // The weapon in hand stands out; the lightning gun's picture is longer.
        func standOut(_ index: Int) -> Int { index != 6 ? 8 : hud.missionPack == .hipnotic ? 16 : 32 }
        // *Rogue*: a powered-up weapon in hand takes its plain counterpart's place, owned or not.
        let powered = (0..<5).first { activeWeapon >= PackBit.lavaNailgun && activeWeapon == PackBit.lavaNailgun << $0 }
        for (index, name) in names.enumerated() {
            if let powered, index == powered + 2 {
                draw(
                    ["r_lava", "r_superlava", "r_gren", "r_multirock", "r_plasma"][powered],
                    standingOut: standOut(index))
            } else if items & (InventoryBit.shotgun << index) != 0 {
                let inHand = activeWeapon == Int(InventoryBit.shotgun << index)
                draw(Self.weaponPrefix(weaponFlash(bit: index)) + name, standingOut: inHand ? standOut(index) : 0)
            }
            if index == 4, hud.missionPack == .hipnotic, items & PackBit.proximityGun != 0 {
                let inHand = activeWeapon == Int(PackBit.proximityGun)
                draw(Self.weaponPrefix(weaponFlash(bit: 16)) + "prox_gren", standingOut: inHand ? 8 : 0)
            }
        }
        guard hud.missionPack == .hipnotic else { return }
        for (index, name) in ["laser", "mjolnir"].enumerated() {
            let bit = PackBit.hipnoticWeapons[index]
            guard items & (1 << UInt32(bit)) != 0 else { continue }
            let inHand = activeWeapon == Int(Int32(bitPattern: 1 << UInt32(bit)))
            draw(Self.weaponPrefix(weaponFlash(bit: bit)) + name, standingOut: inHand ? 8 : 0)
        }
    }

    /// Draws up to eight players by frags at the top left, below the notify lines.
    ///
    /// - Parameter screen: The canvas to draw on.
    private func drawFragList(into screen: inout IndexedFramebuffer) {
        var y = 40
        for slot in Self.rankedPlayers(hud.scores).prefix(8) {
            let score = hud.scores[slot]
            screen.fill(x: 16, y: y + 1, width: 40, height: 3, color: Self.swatch(score.colors & 0xF0))
            screen.fill(x: 16, y: y + 4, width: 40, height: 4, color: Self.swatch((score.colors & 15) << 4))
            for (offset, character) in Self.fragText(score.frags).prefix(3).enumerated() {
                screen.drawCharacter(character, x: 24 + 8 * offset, y: y, sheet: pictures.characters)
            }
            if slot == hud.viewEntity - 1 {
                screen.drawCharacter(16, x: 16, y: y, sheet: pictures.characters)
                screen.drawCharacter(17, x: 48, y: y, sheet: pictures.characters)
            }
            let name = score.name.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) }
            screen.drawString(name.prefix(15), x: 64, y: y, sheet: pictures.characters)
            y += 10
        }
    }

    /// Draws the player's face as the classic bar does, without its team colours.
    ///
    /// - Parameters:
    ///   - corner: The canvas position of the face's top left.
    ///   - screen: The canvas to draw on.
    private func drawModernFace(at corner: Corner, into screen: inout IndexedFramebuffer) {
        let items = hud.items
        let name: String
        if items.contains([.invisibility, .invulnerability]) {
            name = "face_inv2"
        } else if items.contains(.quad) {
            name = "face_quad"
        } else if items.contains(.invisibility) {
            name = "face_invis"
        } else if items.contains(.invulnerability) {
            name = "face_invul2"
        } else {
            let health = hud.stats[.health]
            let level = max(0, health >= 100 ? 4 : health / 20)
            name = hud.time <= hud.faceFlinchTime ? "face_p\(5 - level)" : "face\(5 - level)"
        }
        drawModernPicture(name, x: corner.x, y: corner.y, into: &screen)
    }

    /// Draws a number of up to three big digits, right-aligned, clipped to the canvas.
    ///
    /// - Parameters:
    ///   - number: The value to show; a negative value gets a minus sign.
    ///   - x: The left edge of the three-digit field, in canvas pixels.
    ///   - y: The top edge of the digits, in canvas pixels.
    ///   - alternate: A Boolean value that selects the red digits (`anum_`) instead of the normal ones.
    ///   - screen: The canvas to draw on.
    private func drawModernNumber(
        _ number: Int, x: Int, y: Int, alternate: Bool, into screen: inout IndexedFramebuffer
    ) {
        let text = Array(String(Int32(truncatingIfNeeded: number)).utf8)
        var column = x + max(0, 3 - text.count) * 24
        for character in text.suffix(3) {
            let name = character == UInt8(ascii: "-") ? "minus" : String(UnicodeScalar(character))
            if let image = pictures.wadPicture((alternate ? "anum_" : "num_") + name) {
                screen.drawClippedPicture(image, x: column, y: y, masked: true)
            }
            column += 24
        }
    }

    /// Draws a WAD picture with palette index 255 see-through, clipped to the canvas.
    ///
    /// - Parameters:
    ///   - name: The picture's name in `gfx.wad`; nothing is drawn if there is none.
    ///   - x: The picture's left edge, in canvas pixels.
    ///   - y: The picture's top edge, in canvas pixels.
    ///   - screen: The canvas to draw on.
    private func drawModernPicture(_ name: String, x: Int, y: Int, into screen: inout IndexedFramebuffer) {
        guard let image = pictures.wadPicture(name) else { return }
        screen.drawClippedPicture(image, x: x, y: y, masked: true)
    }

}
