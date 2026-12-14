// SPDX-License-Identifier: GPL-2.0-or-later
// Scores and level-end screens follow id Software's WinQuake sbar.c (Sbar_SortFrags, Sbar_ColorForMap,
// Sbar_DrawFrags, Sbar_DeathmatchOverlay, Sbar_IntermissionNumber, Sbar_IntermissionOverlay,
// Sbar_FinaleOverlay).
import Foundation
import QuakeAssets
import QuakeClient
import QuakeFoundation

extension StatusBar {
    /// Returns the slots of the named players, most frags first.
    ///
    /// Follows WinQuake's `Sbar_SortFrags` (`sbar.c`). It is a bubble sort, so players with equal frags keep
    /// slot order.
    ///
    /// ```swift
    /// let ranked = StatusBar.rankedPlayers(hud.scores)
    /// let leader = ranked.first.map { hud.scores[$0].name }
    /// ```
    ///
    /// - Parameter scores: The score rows, one for each player slot.
    /// - Returns: The indices into `scores` of the rows that have a name, sorted by falling frag count.
    static func rankedPlayers(_ scores: [PlayerScore]) -> [Int] {
        var order = scores.indices.filter { !scores[$0].name.isEmpty }
        for pass in 0..<order.count {
            for index in 0..<max(0, order.count - 1 - pass)
            where scores[order[index]].frags < scores[order[index + 1]].frags {
                order.swapAt(index, index + 1)
            }
        }
        return order
    }

    /// Returns the palette index that shows a player colour on the score bars.
    ///
    /// Follows WinQuake's `Sbar_ColorForMap` (`sbar.c`), which adds 8 to the colour's first palette entry.
    ///
    /// - Parameter row: The colour's first palette index: the four-bit colour shifted left by four.
    /// - Returns: `row` plus 8, truncated to a byte.
    static func swatch(_ row: Int) -> UInt8 { UInt8(truncatingIfNeeded: row + 8) }

    /// Returns a frag count as three characters, right-aligned and space-padded.
    ///
    /// - Parameter frags: The frag count, which may be negative.
    /// - Returns: The character codes of `frags` formatted with `%3i`, so a larger count is longer than three.
    static func fragText(_ frags: Int) -> [UInt8] {
        Array(String(format: "%3i", Int32(truncatingIfNeeded: frags)).utf8)
    }

    /// Draws the top four players' colours and frags beside the inventory.
    ///
    /// Follows WinQuake's `Sbar_DrawFrags` (`sbar.c`). The view's own player gets a pair of brackets.
    ///
    /// - Parameter screen: The canvas to draw on.
    func drawFrags(into screen: inout IndexedFramebuffer) {
        var x = 23
        let y = screenHeight - Self.height - 23
        let offset = (screenWidth - 320) >> 1
        for slot in Self.rankedPlayers(hud.scores).prefix(4) {
            let score = hud.scores[slot]
            screen.fill(x: x * 8 + 10 + offset, y: y, width: 28, height: 4, color: Self.swatch(score.colors & 0xF0))
            screen.fill(
                x: x * 8 + 10 + offset, y: y + 4, width: 28, height: 3, color: Self.swatch((score.colors & 15) << 4))
            for (offset, character) in Self.fragText(score.frags).prefix(3).enumerated() {
                drawCharacter(character, x: (x + 1 + offset) * 8, y: -24, into: &screen)
            }
            if slot == hud.viewEntity - 1 {
                drawCharacter(16, x: x * 8 + 2, y: -24, into: &screen)
                drawCharacter(17, x: (x + 4) * 8 - 4, y: -24, into: &screen)
            }
            x += 4
        }
    }

    /// Draws the level-completed screen with time, secrets and kills.
    ///
    /// Follows WinQuake's `Sbar_IntermissionOverlay` (`sbar.c`). A deathmatch shows the rankings instead.
    ///
    /// - Parameter screen: The canvas to draw on.
    func drawIntermission(into screen: inout IndexedFramebuffer) {
        if hud.gameType == Self.deathmatch {
            return Self.drawRankings(pictures: pictures, hud: hud, into: &screen)
        }
        if let complete = pictures.loadedPicture(at: "gfx/complete.lmp") { screen.drawPicture(complete, x: 64, y: 24) }
        if let inter = pictures.loadedPicture(at: "gfx/inter.lmp") { screen.drawMaskedPicture(inter, x: 0, y: 56) }
        let completed = Int(Int32(saturating: hud.completedTime))
        let minutes = completed / 60
        let seconds = completed - minutes * 60
        drawLargeNumber(minutes, x: 160, y: 64, into: &screen)
        drawLarge("num_colon", x: 234, y: 64, into: &screen)
        drawLarge("num_\(seconds / 10)", x: 246, y: 64, into: &screen)
        drawLarge("num_\(seconds % 10)", x: 266, y: 64, into: &screen)
        drawLargeNumber(hud.stats[.secrets], x: 160, y: 104, into: &screen)
        drawLarge("num_slash", x: 232, y: 104, into: &screen)
        drawLargeNumber(hud.stats[.totalSecrets], x: 240, y: 104, into: &screen)
        drawLargeNumber(hud.stats[.monsters], x: 160, y: 144, into: &screen)
        drawLarge("num_slash", x: 232, y: 144, into: &screen)
        drawLargeNumber(hud.stats[.totalMonsters], x: 240, y: 144, into: &screen)
    }

    /// Draws the episode-end banner, centred across the canvas.
    ///
    /// Follows WinQuake's `Sbar_FinaleOverlay` (`sbar.c`). Nothing is drawn if `gfx/finale.lmp` isn't loaded.
    ///
    /// - Parameter screen: The canvas to draw on.
    func drawFinale(into screen: inout IndexedFramebuffer) {
        guard let finale = pictures.loadedPicture(at: "gfx/finale.lmp") else { return }
        screen.drawMaskedPicture(finale, x: (screen.canvasWidth - finale.width) / 2, y: 16)
    }

    /// Draws a number of up to three big digits, right-aligned, at canvas coordinates.
    ///
    /// Follows WinQuake's `Sbar_IntermissionNumber` (`sbar.c`): like ``drawNumber(_:x:digits:alternate:into:)``,
    /// but not relative to the bar.
    ///
    /// - Parameters:
    ///   - number: The value to show; a negative value gets a minus sign.
    ///   - x: The left edge of the three-digit field, in canvas pixels.
    ///   - y: The top edge of the digits, in canvas pixels.
    ///   - screen: The canvas to draw on.
    private func drawLargeNumber(_ number: Int, x: Int, y: Int, into screen: inout IndexedFramebuffer) {
        let text = Array(String(Int32(truncatingIfNeeded: number)).utf8)
        var column = x + max(0, 3 - text.count) * 24
        for character in text.suffix(3) {
            let name = character == UInt8(ascii: "-") ? "minus" : String(UnicodeScalar(character))
            drawLarge("num_" + name, x: column, y: y, into: &screen)
            column += 24
        }
    }

    /// Draws a WAD picture with palette index 255 see-through, at canvas coordinates.
    ///
    /// - Parameters:
    ///   - name: The picture's name in `gfx.wad`.
    ///   - x: The picture's left edge, in canvas pixels.
    ///   - y: The picture's top edge, in canvas pixels.
    ///   - screen: The canvas to draw on.
    private func drawLarge(_ name: String, x: Int, y: Int, into screen: inout IndexedFramebuffer) {
        guard let image = pictures.wadPicture(name) else { return }
        screen.drawMaskedPicture(image, x: x, y: y)
    }
}

extension StatusBar {
    /// Draws the ranking picture and every player's colours, frags and name.
    ///
    /// Follows WinQuake's `Sbar_DeathmatchOverlay` (`sbar.c`). It is static so that the intermission and the
    /// scoreboard can share it. On a wide canvas the layout is centred.
    ///
    /// - Parameters:
    ///   - pictures: The pictures and character sheet to draw with.
    ///   - hud: The state that holds the score rows and the view's player.
    ///   - screen: The canvas to draw on.
    static func drawRankings(pictures: PictureLibrary, hud: HUDState, into screen: inout IndexedFramebuffer) {
        let offset = (screen.canvasWidth - 320) >> 1
        if let ranking = pictures.loadedPicture(at: "gfx/ranking.lmp") {
            screen.drawPicture(ranking, x: (320 - ranking.width) / 2 + offset, y: 8)
        }
        let x = 80 + offset
        var y = 40
        for slot in StatusBar.rankedPlayers(hud.scores) {
            let score = hud.scores[slot]
            screen.fill(x: x, y: y, width: 40, height: 4, color: StatusBar.swatch(score.colors & 0xF0))
            screen.fill(x: x, y: y + 4, width: 40, height: 4, color: StatusBar.swatch((score.colors & 15) << 4))
            for (offset, character) in StatusBar.fragText(score.frags).prefix(3).enumerated() {
                screen.drawCharacter(character, x: x + 8 * (offset + 1), y: y, sheet: pictures.characters)
            }
            if slot == hud.viewEntity - 1 { screen.drawCharacter(12, x: x - 8, y: y, sheet: pictures.characters) }
            let name = score.name.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) }
            screen.drawString(name, x: x + 64, y: y, sheet: pictures.characters)
            y += 10
        }
    }
}

extension StatusBar {
    /// Draws the players nearest in rank to this one, right of the bar, on a screen 512 or more wide.
    ///
    /// Follows WinQuake's `Sbar_MiniDeathmatchOverlay` (`sbar.c`). It shows as many rows as `lines` allows,
    /// eight pixels each, and nothing when fewer than three fit.
    ///
    /// - Parameter screen: The canvas to draw on.
    func drawMiniDeathmatchOverlay(into screen: inout IndexedFramebuffer) {
        guard screenWidth >= 512, lines > 0 else { return }
        let ranked = Self.rankedPlayers(hud.scores)
        let shown = lines / 8
        guard shown >= 3 else { return }
        var first = ranked.firstIndex(of: hud.viewEntity - 1).map { $0 - shown / 2 } ?? 0
        first = max(0, min(first, ranked.count - shown))
        let x = 324
        var y = screenHeight - lines
        for slot in ranked.dropFirst(first) where y < screenHeight - 8 {
            let score = hud.scores[slot]
            screen.fill(x: x, y: y + 1, width: 40, height: 3, color: Self.swatch(score.colors & 0xF0))
            screen.fill(x: x, y: y + 4, width: 40, height: 4, color: Self.swatch((score.colors & 15) << 4))
            for (offset, character) in Self.fragText(score.frags).prefix(3).enumerated() {
                screen.drawCharacter(character, x: x + 8 * (offset + 1), y: y, sheet: pictures.characters)
            }
            if slot == hud.viewEntity - 1 {
                screen.drawCharacter(16, x: x, y: y, sheet: pictures.characters)
                screen.drawCharacter(17, x: x + 32, y: y, sheet: pictures.characters)
            }
            let name = score.name.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) }
            screen.drawString(name, x: x + 48, y: y, sheet: pictures.characters)
            y += 8
        }
    }
}
