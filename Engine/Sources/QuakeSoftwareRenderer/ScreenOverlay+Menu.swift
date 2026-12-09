// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake menu.c (M_Draw, M_DrawPic, M_DrawTransPic, M_DrawCharacter) and draw.c
// (Draw_FadeScreen, Draw_ConsoleBackground).
import QuakeAssets
import QuakeClient

extension ScreenOverlay {
    /// M_Draw: the menu goes over everything else, last.
    mutating func drawMenu(_ menu: [MenuDrawing], into framebuffer: inout IndexedFramebuffer) {
        for step in menu {
            switch step {
            case .fadeScreen:
                framebuffer.fadeScreen()
            case .consoleBackground:
                if let background = pictures.loadedPicture(at: PictureLibrary.consoleBackground) {
                    framebuffer.drawConsoleBackground(background, lines: framebuffer.height)
                }
            case .picture(let path, let x, let y):
                if let picture = pictures.picture(at: path) { framebuffer.drawPicture(picture, x: x, y: y) }
            case .centredPicture(let path, let y):
                if let picture = pictures.picture(at: path) {
                    framebuffer.drawPicture(picture, x: (320 - picture.width) / 2, y: y)
                }
            case .maskedPicture(let path, let x, let y):
                if let picture = pictures.picture(at: path) { framebuffer.drawMaskedPicture(picture, x: x, y: y) }
            case .character(let character, let x, let y):
                framebuffer.drawCharacter(character, x: x, y: y, sheet: pictures.characters)
            }
        }
    }
}
