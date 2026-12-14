// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake menu.c (M_Draw, M_DrawPic, M_DrawTransPic, M_DrawCharacter) and draw.c
// (Draw_FadeScreen, Draw_ConsoleBackground).
import QuakeAssets
import QuakeClient

extension ScreenOverlay {
    /// Draws the menu's steps over everything else, last, as M_Draw does.
    ///
    /// Menus are laid out on 320 by 200 and centred across a wider screen (`(vid.width - 320) >> 1`). When
    /// ``OverlayLayout/centresMenusVertically`` is set they are centred down the screen too. Each step is
    /// drawn in order, so later steps cover earlier ones. A step whose picture isn't in the library is
    /// skipped.
    ///
    /// ```swift
    /// overlay.drawMenu(hud.screen.menu, into: &framebuffer)
    /// ```
    ///
    /// - Parameters:
    ///   - menu: The menu's drawing steps for this frame, in drawing order. Positions are in the menu's
    ///     320 by 200 area.
    ///   - framebuffer: The indexed framebuffer to draw into.
    mutating func drawMenu(_ menu: [MenuDrawing], into framebuffer: inout IndexedFramebuffer) {
        let dx = (framebuffer.canvasWidth - 320) >> 1
        let dy = layout.centresMenusVertically ? (framebuffer.canvasHeight - 200) >> 1 : 0
        for step in menu {
            switch step {
            case .fadeScreen:
                framebuffer.fadeScreen()
            case .consoleBackground:
                if let background = pictures.loadedPicture(at: PictureLibrary.consoleBackground) {
                    framebuffer.drawConsoleBackground(background, lines: framebuffer.canvasHeight)
                }
            case .picture(let path, let x, let y):
                if let picture = pictures.picture(at: path) { framebuffer.drawPicture(picture, x: x + dx, y: y + dy) }
            case .centredPicture(let path, let y):
                if let picture = pictures.picture(at: path) {
                    framebuffer.drawPicture(picture, x: (320 - picture.width) / 2 + dx, y: y + dy)
                }
            case .maskedPicture(let path, let x, let y):
                if let picture = pictures.picture(at: path) {
                    framebuffer.drawMaskedPicture(picture, x: x + dx, y: y + dy)
                }
            case .character(let character, let x, let y):
                framebuffer.drawCharacter(character, x: x + dx, y: y + dy, sheet: pictures.characters)
            }
        }
    }
}
