// SPDX-License-Identifier: GPL-2.0-or-later
// The mission packs' status bar, checked against WinQuake sbar.c's MED (Hipnotic) and PGM (Rogue) blocks and
// vkQuake's Sbar_DrawModern: each test signs on to a pack level, sets the inventory, and looks for the pictures
// sbar.c would draw, where it would draw them.
import Foundation
import QuakeAssets
import QuakeClient
import QuakeHost
import QuakeTestSupport
import Testing

@testable import QuakeSoftwareRenderer

@Suite("Mission-pack status bar", .tags(.retailData), .enabled(if: RetailData.isAvailable))
struct MissionPackHUDTests {
    /// A signed-on level of the pack, its pictures and the HUD as the client made it.
    static func level(_ game: String, map: String) throws -> (PictureLibrary, HUDState) {
        try #require(RetailData.hasMissionPack(game), "\(game) is not beside id1")
        let directory = try #require(RetailData.directory)
        let assets = try GameAssets(files: GameFileSystem(directory: directory, game: game))
        var session = try GameSession(assets: assets)
        session.start(scripts: ScriptedPlay.PackScriptsOnly(files: assets.files), launchArguments: ["+map", map])
        for _ in 0..<600 where !session.client.isSignedOn { _ = session.advance(by: 1 / 60) }
        let hud = try #require(session.latestRenderFrame?.hud)
        #expect(hud.missionPack?.rawValue == game)
        return (try PictureLibrary(assets: assets), hud)
    }

    static func draw(_ hud: HUDState, pictures: PictureLibrary, modern: Bool = false) -> IndexedFramebuffer {
        // The modern HUD's weapon column reaches past x 320, so it is drawn on a wider screen.
        let (width, height) = modern ? (640, 400) : (320, 200)
        var screen = IndexedFramebuffer(width: width, height: height)
        let bar = StatusBar(pictures: pictures, hud: hud, lines: 48, screenWidth: width, screenHeight: height)
        if modern { bar.drawModern(into: &screen) } else { bar.draw(into: &screen) }
        return screen
    }

    /// Whether the picture's opaque pixels are on the screen at `x`, `y`; `share` of them for a background that
    /// numbers and icons are drawn over.
    static func shows(
        _ name: String, at x: Int, _ y: Int, share: Double = 1, in screen: IndexedFramebuffer, pictures: PictureLibrary
    ) -> Bool {
        guard let image = pictures.wadPicture(name) else { return false }
        var opaque = 0
        var matching = 0
        for row in 0..<image.height {
            // The modern HUD leaves weapons not in hand partly past the right edge; only what shows counts.
            for column in 0..<image.width
            where image.pixels[row * image.width + column] != 255 && x + column < screen.width {
                opaque += 1
                if screen.pixels[screen.offset(x: x + column, y: y + row)] == image.pixels[row * image.width + column] {
                    matching += 1
                } else if share == 1 {
                    return false
                }
            }
        }
        return Double(matching) >= share * Double(opaque)
    }

    /// Whether the picture is anywhere on the screen.
    static func showsAnywhere(_ name: String, in screen: IndexedFramebuffer, pictures: PictureLibrary) -> Bool {
        guard let image = pictures.wadPicture(name) else { return false }
        for y in 0...(screen.height - image.height) {
            for x in 0...(screen.width - image.width / 2) where shows(name, at: x, y, in: screen, pictures: pictures) {
                return true
            }
        }
        return false
    }

    /// Which of *Rogue*'s two inventory bars is drawn, from the pixels where they differ.
    static func rogueBar(in screen: IndexedFramebuffer, pictures: PictureLibrary) throws -> String? {
        let first = try #require(pictures.wadPicture("r_invbar1"))
        let second = try #require(pictures.wadPicture("r_invbar2"))
        let differing = first.pixels.indices.filter { first.pixels[$0] != second.pixels[$0] }
        let shown = differing.map { screen.pixels[screen.offset(x: $0 % first.width, y: 152 + $0 / first.width)] }
        if shown == differing.map({ first.pixels[$0] }) { return "r_invbar1" }
        if shown == differing.map({ second.pixels[$0] }) { return "r_invbar2" }
        return nil
    }

    @Test("Rogue: the lava nailgun in hand swaps the inventory bar, the weapon, the armour and the ammunition")
    func rogueInventory() throws {
        let (pictures, start) = try Self.level("rogue", map: "r1m1")
        var hud = start
        hud.items = ItemFlags(rawValue: 1 | 4 | 1 << 24 | 1 << 26)
        hud.stats[.activeWeapon] = 4096
        let screen = Self.draw(hud, pictures: pictures)
        // The bar is 48 lines: the main bar at 176, the inventory at 152.
        #expect(try Self.rogueBar(in: screen, pictures: pictures) == "r_invbar1")
        #expect(Self.shows("r_lava", at: 48, 160, in: screen, pictures: pictures))
        #expect(Self.shows("sb_armor2", at: 0, 176, in: screen, pictures: pictures))
        #expect(Self.shows("r_ammolava", at: 224, 176, in: screen, pictures: pictures))
        hud.stats[.activeWeapon] = 4
        #expect(try Self.rogueBar(in: Self.draw(hud, pictures: pictures), pictures: pictures) == "r_invbar2")
    }

    @Test("Rogue: in team games 4 to 6 the face gives way to the team colours")
    func rogueTeamBorder() throws {
        let (pictures, start) = try Self.level("rogue", map: "r1m1")
        var hud = start
        var first = PlayerScore()
        first.name = "a"
        first.frags = 7
        first.colors = 0x4D
        var second = PlayerScore()
        second.name = "b"
        hud.scores = [first, second]
        hud.viewEntity = 1
        hud.teamPlay = 4
        let screen = Self.draw(hud, pictures: pictures)
        #expect(Self.shows("r_teambord", at: 112, 176, share: 0.25, in: screen, pictures: pictures))
        #expect(screen.pixels[screen.offset(x: 113, y: 179)] == 4 * 16 + 8)
        #expect(screen.pixels[screen.offset(x: 113, y: 188)] == 13 * 16 + 8)
        hud.teamPlay = 0
        let face = Self.draw(hud, pictures: pictures)
        #expect(!Self.shows("r_teambord", at: 112, 176, share: 0.25, in: face, pictures: pictures))
    }

    @Test("Hipnotic: the laser cannon, Mjolnir, the proximity gun and the keys on the main bar")
    func hipnoticInventory() throws {
        let (pictures, start) = try Self.level("hipnotic", map: "hip1m1")
        var hud = start
        hud.items = ItemFlags(rawValue: 1 | 1 << 23 | 1 << 7 | 1 << 16 | 1 << 17 | 1 << 18 | 1 << 24)
        hud.stats[.activeWeapon] = 1 << 23
        let screen = Self.draw(hud, pictures: pictures)
        #expect(Self.shows("inv2_laser", at: 176, 160, in: screen, pictures: pictures))
        #expect(Self.shows("inv_mjolnir", at: 200, 160, in: screen, pictures: pictures))
        // No grenade launcher: the proximity gun has the slot to itself.
        #expect(Self.shows("inv_prox", at: 96, 160, in: screen, pictures: pictures))
        #expect(Self.shows("sb_key1", at: 209, 179, in: screen, pictures: pictures))
        #expect(Self.shows("sb_key2", at: 209, 188, in: screen, pictures: pictures))
        #expect(Self.shows("sb_wsuit", at: 288, 160, in: screen, pictures: pictures))
        hud.items.insert(ItemFlags(rawValue: 16))
        let both = Self.draw(hud, pictures: pictures)
        #expect(Self.shows("inv_prox_gren", at: 96, 160, in: both, pictures: pictures))
    }

    @Test("The modern HUD shows the packs' weapons and items")
    func modernHUD() throws {
        let (rogue, rogueStart) = try Self.level("rogue", map: "r1m1")
        var hud = rogueStart
        hud.items = ItemFlags(rawValue: 1 | 4 | 1 << 26 | 1 << 29)
        hud.stats[.activeWeapon] = 4096
        let screen = Self.draw(hud, pictures: rogue, modern: true)
        #expect(Self.showsAnywhere("r_lava", in: screen, pictures: rogue))
        #expect(Self.showsAnywhere("r_ammolava", in: screen, pictures: rogue))
        #expect(Self.showsAnywhere("r_shield1", in: screen, pictures: rogue))

        let (hipnotic, hipnoticStart) = try Self.level("hipnotic", map: "hip1m1")
        hud = hipnoticStart
        hud.items = ItemFlags(rawValue: 1 | 1 << 23 | 1 << 7 | 1 << 16)
        hud.stats[.activeWeapon] = 1
        let packScreen = Self.draw(hud, pictures: hipnotic, modern: true)
        for name in ["inv_laser", "inv_mjolnir", "inv_prox_gren"] {
            #expect(Self.showsAnywhere(name, in: packScreen, pictures: hipnotic), "\(name)")
        }
    }
}
