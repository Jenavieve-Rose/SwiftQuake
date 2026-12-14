// SPDX-License-Identifier: GPL-2.0-or-later
// The status bar follows id Software's WinQuake sbar.c (Sbar_Init, Sbar_DrawPic, Sbar_DrawCharacter,
// Sbar_DrawNum, Sbar_DrawInventory, Sbar_DrawFace, Sbar_Draw, Sbar_SoloScoreboard), with the mission packs'
// changes (MED for *Hipnotic*, PGM for *Rogue*). WinQuake redraws it only when something changed; the pixels it
// leaves are the same as drawing it every frame.
import Foundation
import QuakeAssets
import QuakeClient
import QuakeFoundation

/// The bits of the player's item flags that the status bar reads (`IT_*` in `quakedef.h`).
///
/// The weapons occupy bits 0 to 7 in the order shotgun, super shotgun, nailgun, super nailgun, grenade
/// launcher, rocket launcher, lightning gun, so ``shotgun`` shifted left by a weapon's position is its bit.
/// The status bar tests these against `HUDState.items`.
///
/// ```swift
/// let ownsShotgun = hud.items.rawValue & InventoryBit.shotgun != 0
/// ```
enum InventoryBit {
    /// The shotgun, the first weapon bit (`IT_SHOTGUN`); the other weapons follow it, one bit each.
    static let shotgun: UInt32 = 1

    /// The player has shells (`IT_SHELLS`).
    static let shells: UInt32 = 1 << 8

    /// The player has nails (`IT_NAILS`).
    static let nails: UInt32 = 1 << 9

    /// The player has rockets (`IT_ROCKETS`).
    static let rockets: UInt32 = 1 << 10

    /// The player has cells (`IT_CELLS`).
    static let cells: UInt32 = 1 << 11

    /// The green, yellow and red armour bits, in that order (`IT_ARMOR1` to `IT_ARMOR3`).
    static let armor: [3 of UInt32] = [1 << 13, 1 << 14, 1 << 15]

    /// The position of the first of the six items the inventory shows at x 192: the two keys, the pentagram
    /// of protection, the ring of shadows, the biosuit and the quad damage (`IT_KEY1`, which is `1 << 17`).
    static let firstItem = 17

    /// The position of the first of the four sigil bits (`IT_SIGIL1`, which is `1 << 28`).
    static let firstSigil = 28
}

/// The status bar: the main bar, the inventory above it, the face and the scoreboards.
///
/// A bar is made for each frame from the ``PictureLibrary`` and the `HUDState`, and `draw(into:)` paints
/// it into the bottom of the 2D canvas, as WinQuake's `Sbar_Draw` does. The other files of the type draw the
/// parts of it: scores and the intermission (`StatusBar+Scores.swift`), the mission packs' changes
/// (`StatusBar+MissionPacks.swift`) and the translucent layout the Metal renderer offers
/// (`StatusBar+Modern.swift`). Coordinates passed to the drawing helpers are relative to the bar's top left
/// corner (``top`` and ``left``), so the inventory, which sits above the bar, uses negative `y` values.
///
/// ```swift
/// var bar = StatusBar(pictures: pictures, hud: hud, lines: lineAdjust)
/// bar.screenWidth = framebuffer.canvasWidth
/// bar.screenHeight = framebuffer.canvasHeight
/// bar.draw(into: &framebuffer)
/// ```
struct StatusBar {
    /// The height of the main bar in rows; the inventory sits above it (`SBAR_HEIGHT` in `sbar.h`).
    static let height = 24

    /// The game type of a deathmatch (`GAME_DEATHMATCH` in `protocol.h`).
    static let deathmatch = 1
    /// The pictures behind the numbers and icons, which a translucent bar shows see-through.
    static let backgrounds: Set<String> = ["sbar", "ibar", "scorebar", "r_invbar1", "r_invbar2"]

    /// The pictures and character sheet the bar draws with.
    let pictures: PictureLibrary

    /// The state of the game as the bar shows it: stats, items, scores and the time.
    let hud: HUDState

    /// The number of screen rows the bar takes: 0 for none, 24 for the bar alone, more with the inventory
    /// (`sb_lines`).
    let lines: Int

    /// The width of the canvas the bar draws on, in pixels (`vid.width`).
    var screenWidth = ViewProjection.screenWidth

    /// The height of the canvas the bar draws on, in pixels (`vid.height`).
    var screenHeight = ViewProjection.screenHeight

    /// A Boolean value that indicates whether the bar draws `sbar`, `ibar` and `scorebar`.
    ///
    /// See `OverlayLayout.drawsBarBackgrounds`.
    var drawsBackgrounds = true

    /// The canvas row where the main bar starts.
    var top: Int { screenHeight - Self.height }

    /// The canvas column where the main bar starts.
    ///
    /// This is `Sbar_DrawPic`'s `(vid.width - 320) >> 1`: the bar is centred on a wide screen, except in
    /// deathmatch, where it keeps to the left to leave room for the frag list.
    var left: Int { hud.gameType == Self.deathmatch ? 0 : (screenWidth - 320) >> 1 }

    /// Returns the picture of a given name from the WAD, or `nil` if there is none.
    ///
    /// - Parameter name: The picture's name in `gfx.wad`, such as `"sbar"`.
    /// - Returns: The picture, or `nil` if the WAD has no picture of that name.
    private func picture(_ name: String) -> IndexedImage? { pictures.wadPicture(name) }

    /// Draws the bar, the inventory, the frag list and the scoreboard overlays for the current frame.
    ///
    /// Follows WinQuake's `Sbar_Draw` (`sbar.c`): the backing tile on a wide screen, the inventory and frags
    /// when `lines` is above 24, then the score bar of a dead player or the main bar of a live one.
    ///
    /// ```swift
    /// bar.draw(into: &framebuffer)
    /// ```
    ///
    /// - Parameter screen: The canvas to draw on.
    func draw(into screen: inout IndexedFramebuffer) {
        if lines > 0, screenWidth > 320, drawsBackgrounds, let backTile = pictures.wadPicture("backtile") {
            screen.tile(backTile, x: 0, y: screenHeight - lines, width: screenWidth, height: lines)
        }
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
        if screenWidth > 320, hud.gameType == Self.deathmatch { drawMiniDeathmatchOverlay(into: &screen) }
    }

    /// Draws the main bar: armour, face, health and the ammunition in use.
    ///
    /// - Parameter screen: The canvas to draw on.
    private func drawMainBar(into screen: inout IndexedFramebuffer) {
        drawPicture("sbar", x: 0, y: 0, into: &screen)
        let items = hud.items.rawValue
        if hud.missionPack == .hipnotic {
            // MED: the keys sit on the bar, so the inventory's items do not cover them.
            if items & (1 << UInt32(InventoryBit.firstItem)) != 0 {
                drawPicture("sb_key1", x: 209, y: 3, into: &screen)
            }
            if items & (1 << UInt32(InventoryBit.firstItem + 1)) != 0 {
                drawPicture("sb_key2", x: 209, y: 12, into: &screen)
            }
        }
        if hud.items.contains(.invulnerability) {
            drawNumber(666, x: 24, digits: 3, alternate: true, into: &screen)
            drawPicture("disc", x: 0, y: 0, into: &screen)
        } else {
            let armor = hud.stats[.armor]
            drawNumber(armor, x: 24, digits: 3, alternate: armor <= 25, into: &screen)
            if let name = armorPicture { drawPicture(name, x: 0, y: 0, into: &screen) }
        }
        drawFace(into: &screen)
        let health = hud.stats[.health]
        drawNumber(health, x: 136, digits: 3, alternate: health <= 25, into: &screen)
        if let name = ammoPicture { drawPicture(name, x: 224, y: 0, into: &screen) }
        let ammo = hud.stats[.ammo]
        drawNumber(ammo, x: 248, digits: 3, alternate: ammo <= 10, into: &screen)
    }

    /// Draws the player's face: powerup faces first, then one of five pain levels, flinching after damage.
    ///
    /// Follows WinQuake's `Sbar_DrawFace` (`sbar.c`). In a *Rogue* team game the team border replaces it.
    ///
    /// - Parameter screen: The canvas to draw on.
    private func drawFace(into screen: inout IndexedFramebuffer) {
        if showsTeamBorder { return drawTeamBorder(into: &screen) }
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

    /// Draws the inventory above the bar: weapons (flashing after pickup), ammo counts, items and sigils.
    ///
    /// Follows WinQuake's `Sbar_DrawInventory` (`sbar.c`), with the mission packs' changes.
    ///
    /// - Parameter screen: The canvas to draw on.
    private func drawInventory(into screen: inout IndexedFramebuffer) {
        drawPicture(inventoryBarPicture, x: 0, y: -24, into: &screen)
        let items = hud.items.rawValue
        let weaponNames = ["shotgun", "sshotgun", "nailgun", "snailgun", "rlaunch", "srlaunch", "lightng"]
        for (index, name) in weaponNames.enumerated() where items & (InventoryBit.shotgun << index) != 0 {
            var flash = Int(Int32(saturating: (hud.time - pickupTime(index)) * 10))
            if flash >= 10 {
                flash = hud.stats[.activeWeapon] == Int(InventoryBit.shotgun << index) ? 1 : 0
            } else {
                flash = flash % 5 + 2
            }
            drawPicture(Self.weaponPrefix(flash) + name, x: index * 24, y: -16, into: &screen)
        }
        switch hud.missionPack {
        case .hipnotic: drawHipnoticWeapons(into: &screen)
        case .rogue: drawRoguePoweredWeapon(into: &screen)
        case nil: break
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
            // MED: *Hipnotic* draws its keys on the bar instead.
            if hud.missionPack != .hipnotic || index > 1 {
                drawPicture(name, x: 192 + index * 16, y: -16, into: &screen)
            }
        }
        if let (firstBit, names) = Self.packItems[hud.missionPack] {
            for (index, name) in names.enumerated() where items & (1 << UInt32(firstBit + index)) != 0 {
                drawPicture(name, x: 288 + index * 16, y: -16, into: &screen)
            }
        }
        guard hud.missionPack != .rogue else { return }  // PGM: *Rogue*'s items take the sigils' place.
        for index in 0..<4 where items & (1 << UInt32(InventoryBit.firstSigil + index)) != 0 {
            drawPicture("sb_sigil\(index + 1)", x: 320 - 32 + index * 8, y: -16, into: &screen)
        }
    }

    /// Returns the time the player picked up the item with a given bit.
    ///
    /// - Parameter bit: The item's bit position in the item flags.
    /// - Returns: The time in seconds, or 0 when the position is outside the recorded times.
    private func pickupTime(_ bit: Int) -> Double {
        hud.itemPickupTimes.indices.contains(bit) ? hud.itemPickupTimes[bit] : 0
    }

    /// Draws the kills, secrets, time and level name over the score bar.
    ///
    /// Follows WinQuake's `Sbar_SoloScoreboard` (`sbar.c`).
    ///
    /// - Parameter screen: The canvas to draw on.
    func drawSoloScoreboard(into screen: inout IndexedFramebuffer) {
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

    /// Draws a number in big digits, right-aligned, keeping the last `digits` characters.
    ///
    /// Follows WinQuake's `Sbar_DrawNum` (`sbar.c`).
    ///
    /// - Parameters:
    ///   - number: The value to show; a negative value gets a minus sign.
    ///   - x: The bar-relative column of the first digit's slot, in pixels.
    ///   - digits: The width of the field in digits; a shorter number is pushed right.
    ///   - alternate: A Boolean value that selects the red digits (`anum_`) instead of the normal ones.
    ///   - screen: The canvas to draw on.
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

    /// Draws a WAD picture relative to the bar.
    ///
    /// A bar background is skipped when ``drawsBackgrounds`` is `false`.
    ///
    /// - Parameters:
    ///   - name: The picture's name in `gfx.wad`.
    ///   - x: The picture's left edge, in pixels from ``left``.
    ///   - y: The picture's top edge, in pixels from ``top``; negative above the bar.
    ///   - masked: A Boolean value that selects drawing with palette index 255 see-through.
    ///   - screen: The canvas to draw on.
    func drawPicture(_ name: String, x: Int, y: Int, masked: Bool = false, into screen: inout IndexedFramebuffer) {
        guard drawsBackgrounds || !Self.backgrounds.contains(name), let image = picture(name) else { return }
        if masked {
            screen.drawMaskedPicture(image, x: x + left, y: y + top)
        } else {
            screen.drawPicture(image, x: x + left, y: y + top)
        }
    }

    /// Draws one character from the character sheet, relative to the bar.
    ///
    /// - Parameters:
    ///   - character: The character's code in the sheet.
    ///   - x: The character's left edge, in pixels from ``left``, plus 4 as `Sbar_DrawCharacter` adds.
    ///   - y: The character's top edge, in pixels from ``top``.
    ///   - screen: The canvas to draw on.
    func drawCharacter(_ character: UInt8, x: Int, y: Int, into screen: inout IndexedFramebuffer) {
        screen.drawCharacter(character, x: x + left + 4, y: y + top, sheet: pictures.characters)
    }

    /// Draws a string, relative to the bar.
    ///
    /// - Parameters:
    ///   - text: The text, one byte for each character.
    ///   - x: The first character's left edge, in pixels from ``left``.
    ///   - y: The characters' top edge, in pixels from ``top``.
    ///   - screen: The canvas to draw on.
    func drawString(_ text: String, x: Int, y: Int, into screen: inout IndexedFramebuffer) {
        drawString(Array(text.utf8), x: x, y: y, into: &screen)
    }

    /// Draws a string of raw character codes, relative to the bar.
    ///
    /// - Parameters:
    ///   - text: The character codes in the character sheet.
    ///   - x: The first character's left edge, in pixels from ``left``.
    ///   - y: The characters' top edge, in pixels from ``top``.
    ///   - screen: The canvas to draw on.
    func drawString(_ text: [UInt8], x: Int, y: Int, into screen: inout IndexedFramebuffer) {
        screen.drawString(text, x: x + left, y: y + top, sheet: pictures.characters)
    }
}
