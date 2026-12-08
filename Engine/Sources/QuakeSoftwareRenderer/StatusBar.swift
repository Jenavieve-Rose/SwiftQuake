// SPDX-License-Identifier: GPL-2.0-or-later
// The status bar follows id Software's WinQuake sbar.c (Sbar_Init, Sbar_DrawPic, Sbar_DrawCharacter,
// Sbar_DrawNum, Sbar_DrawInventory, Sbar_DrawFace, Sbar_Draw, Sbar_SoloScoreboard). WinQuake redraws it only
// when something changed; the pixels it leaves are the same as drawing it every frame.
import Foundation
import QuakeAssets
import QuakeClient
import QuakeFoundation

/// The inventory bits the status bar reads (`IT_*` in quakedef.h).
enum InventoryBit {
    static let shotgun: UInt32 = 1
    static let shells: UInt32 = 1 << 8
    static let nails: UInt32 = 1 << 9
    static let rockets: UInt32 = 1 << 10
    static let cells: UInt32 = 1 << 11
    static let armor: [3 of UInt32] = [1 << 13, 1 << 14, 1 << 15]
    static let firstItem = 17
    static let firstSigil = 28
}

/// Draws the bar, inventory and face from the HUD state into the bottom of the screen.
struct StatusBar {
    /// `SBAR_HEIGHT`: the main bar's rows; the inventory sits above it.
    static let height = 24
    /// `GAME_DEATHMATCH`.
    static let deathmatch = 1

    let pictures: PictureLibrary
    let hud: HUDState
    let lines: Int

    private var top: Int { ViewProjection.screenHeight - Self.height }

    private func picture(_ name: String) -> IndexedImage? { pictures.wadPicture(name) }

    /// Sbar_Draw.
    func draw(into screen: inout IndexedFramebuffer) {
        if lines > 24 {
            drawInventory(into: &screen)
            if hud.scores.count != 1 { drawFrags(into: &screen) }
        }
        if hud.stats[.health] <= 0 {
            drawPicture("scorebar", x: 0, y: 0, into: &screen)
            drawSoloScoreboard(into: &screen)
            if hud.gameType == Self.deathmatch { Self.drawRankings(pictures: pictures, hud: hud, into: &screen) }
        } else if lines > 0 {
            drawMainBar(into: &screen)
        }
    }

    private func drawMainBar(into screen: inout IndexedFramebuffer) {
        drawPicture("sbar", x: 0, y: 0, into: &screen)
        let items = hud.items.rawValue
        if hud.items.contains(.invulnerability) {
            drawNumber(666, x: 24, digits: 3, alternate: true, into: &screen)
            drawPicture("disc", x: 0, y: 0, into: &screen)
        } else {
            let armor = hud.stats[.armor]
            drawNumber(armor, x: 24, digits: 3, alternate: armor <= 25, into: &screen)
            for (level, name) in [(2, "sb_armor3"), (1, "sb_armor2"), (0, "sb_armor1")]
            where items & InventoryBit.armor[level] != 0 {
                drawPicture(name, x: 0, y: 0, into: &screen)
                break
            }
        }
        drawFace(into: &screen)
        let health = hud.stats[.health]
        drawNumber(health, x: 136, digits: 3, alternate: health <= 25, into: &screen)
        let ammoPictures = [
            (InventoryBit.shells, "sb_shells"), (InventoryBit.nails, "sb_nails"), (InventoryBit.rockets, "sb_rocket"),
            (InventoryBit.cells, "sb_cells"),
        ]
        if let ammo = ammoPictures.first(where: { items & $0.0 != 0 }) {
            drawPicture(ammo.1, x: 224, y: 0, into: &screen)
        }
        let ammo = hud.stats[.ammo]
        drawNumber(ammo, x: 248, digits: 3, alternate: ammo <= 10, into: &screen)
    }

    // Sbar_DrawFace: powerup faces first, then one of five pain levels, flinching after damage.
    private func drawFace(into screen: inout IndexedFramebuffer) {
        let items = hud.items
        if items.contains([.invisibility, .invulnerability]) {
            return drawPicture("face_inv2", x: 112, y: 0, into: &screen)
        }
        if items.contains(.quad) { return drawPicture("face_quad", x: 112, y: 0, into: &screen) }
        if items.contains(.invisibility) { return drawPicture("face_invis", x: 112, y: 0, into: &screen) }
        if items.contains(.invulnerability) { return drawPicture("face_invul2", x: 112, y: 0, into: &screen) }
        let health = hud.stats[.health]
        let level = health >= 100 ? 4 : health / 20
        let flinches = hud.time <= hud.faceFlinchTime
        drawPicture(flinches ? "face_p\(5 - level)" : "face\(5 - level)", x: 112, y: 0, into: &screen)
    }

    // Sbar_DrawInventory: weapons (flashing after pickup), ammo counts, items and sigils.
    private func drawInventory(into screen: inout IndexedFramebuffer) {
        drawPicture("ibar", x: 0, y: -24, into: &screen)
        let items = hud.items.rawValue
        let weaponNames = ["shotgun", "sshotgun", "nailgun", "snailgun", "rlaunch", "srlaunch", "lightng"]
        for (index, name) in weaponNames.enumerated() where items & (InventoryBit.shotgun << index) != 0 {
            var flash = Int(Int32(saturating: (hud.time - pickupTime(index)) * 10))
            if flash >= 10 {
                flash = hud.stats[.activeWeapon] == Int(InventoryBit.shotgun << index) ? 1 : 0
            } else {
                flash = flash % 5 + 2
            }
            let prefix = flash == 0 ? "inv_" : flash == 1 ? "inv2_" : "inva\(flash - 1)_"
            drawPicture(prefix + name, x: index * 24, y: -16, into: &screen)
        }
        for index in 0..<4 {
            let count = String(
                format: "%3i", Int32(truncatingIfNeeded: hud.stats.values[ClientStat.shells.rawValue + index]))
            for (position, digit) in count.utf8.prefix(3).enumerated() where digit != UInt8(ascii: " ") {
                let glyph = UInt8(truncatingIfNeeded: 18 + Int(digit) - Int(UInt8(ascii: "0")))
                drawCharacter(glyph, x: (6 * index + 1 + position) * 8 - 2, y: -24, into: &screen)
            }
        }
        let itemNames = ["sb_key1", "sb_key2", "sb_invis", "sb_invuln", "sb_suit", "sb_quad"]
        for (index, name) in itemNames.enumerated() where items & (1 << UInt32(InventoryBit.firstItem + index)) != 0 {
            drawPicture(name, x: 192 + index * 16, y: -16, into: &screen)
        }
        for index in 0..<4 where items & (1 << UInt32(InventoryBit.firstSigil + index)) != 0 {
            drawPicture("sb_sigil\(index + 1)", x: 320 - 32 + index * 8, y: -16, into: &screen)
        }
    }

    private func pickupTime(_ bit: Int) -> Double {
        hud.itemPickupTimes.indices.contains(bit) ? hud.itemPickupTimes[bit] : 0
    }

    // Sbar_SoloScoreboard: kills, secrets, time and the level's name over the score bar.
    private func drawSoloScoreboard(into screen: inout IndexedFramebuffer) {
        let stats = hud.stats
        let monsters = String(
            format: "Monsters:%3i /%3i", Int32(truncatingIfNeeded: stats[.monsters]),
            Int32(truncatingIfNeeded: stats[.totalMonsters]))
        drawString(monsters, x: 8, y: 4, into: &screen)
        let secrets = String(
            format: "Secrets :%3i /%3i", Int32(truncatingIfNeeded: stats[.secrets]),
            Int32(truncatingIfNeeded: stats[.totalSecrets]))
        drawString(secrets, x: 8, y: 12, into: &screen)
        let minutes = Int(Int32(saturating: hud.time / 60))
        let seconds = Int(Int32(saturating: hud.time - Double(60 * minutes)))
        drawString(
            String(format: "Time :%3i:%i%i", Int32(minutes), Int32(seconds / 10), Int32(seconds % 10)), x: 184, y: 4,
            into: &screen)
        let name = Array(hud.levelName.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) }.prefix(39))
        drawString(name, x: 232 - name.count * 4, y: 12, into: &screen)
    }

    // Sbar_DrawNum: right-aligned big digits, keeping the last `digits` characters.
    private func drawNumber(_ number: Int, x: Int, digits: Int, alternate: Bool, into screen: inout IndexedFramebuffer)
    {
        let text = Array(String(Int32(truncatingIfNeeded: number)).utf8)
        var column = x + max(0, digits - text.count) * 24
        for character in text.suffix(digits) {
            let name = character == UInt8(ascii: "-") ? "minus" : String(UnicodeScalar(character))
            drawPicture((alternate ? "anum_" : "num_") + name, x: column, y: 0, masked: true, into: &screen)
            column += 24
        }
    }

    func drawPicture(_ name: String, x: Int, y: Int, masked: Bool = false, into screen: inout IndexedFramebuffer) {
        guard let image = picture(name) else { return }
        if masked {
            screen.drawMaskedPicture(image, x: x, y: y + top)
        } else {
            screen.drawPicture(image, x: x, y: y + top)
        }
    }

    func drawCharacter(_ character: UInt8, x: Int, y: Int, into screen: inout IndexedFramebuffer) {
        screen.drawCharacter(character, x: x + 4, y: y + top, sheet: pictures.characters)
    }

    func drawString(_ text: String, x: Int, y: Int, into screen: inout IndexedFramebuffer) {
        drawString(Array(text.utf8), x: x, y: y, into: &screen)
    }

    func drawString(_ text: [UInt8], x: Int, y: Int, into screen: inout IndexedFramebuffer) {
        screen.drawString(text, x: x, y: y + top, sheet: pictures.characters)
    }
}
