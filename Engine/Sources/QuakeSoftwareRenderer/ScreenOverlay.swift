// SPDX-License-Identifier: GPL-2.0-or-later
// The 2D layer follows id Software's WinQuake screen.c (SCR_UpdateScreen after V_RenderView, SCR_DrawPause,
// SCR_CheckDrawCenterString, SCR_DrawCenterString, SCR_DrawConsole) in the same order.
import QuakeAssets
import QuakeClient
import QuakeFoundation

/// The 2D layer's state carried between frames: console text and the centre-print countdown.
struct OverlayState: Sendable {
    var console = ConsoleText()
    /// How many of the client's printed texts are already in `console`.
    var printedConsumed = 0
    /// `scr_centertime_off`, counted down by the frame time while the centred text shows.
    var centerTimeRemaining: Float = 0
    var centerPrintTime: Double = -1
    var centerText = ""
    var previousTime: Double?
}

/// How the status bar is drawn. The software renderer always draws WinQuake's bar; the Metal renderer can
/// also draw vkQuake's alternatives (`scr_style`, `scr_sbaralpha`).
public enum HUDStyle: Int, Sendable, CaseIterable {
    /// WinQuake's bar and inventory, the view shrunk above them.
    case classic
    /// The same bar with see-through backgrounds over a full-height view (`scr_sbaralpha` below 1).
    case translucent
    /// vkQuake's modern HUD: health and armour at the bottom left, ammunition at the bottom right and the
    /// weapons down the right edge, over a full-height view.
    case modern

    /// Whether the 3D view fills the screen behind the HUD rather than stopping above the bar.
    public var viewFillsScreen: Bool { self != .classic }
}

/// Where the 2D layer puts things on a screen that may be wider or taller than 320 by 200.
package struct OverlayLayout: Sendable, Equatable {
    package var hudStyle = HUDStyle.classic
    /// vkQuake's CANVAS_MENU: the menus' 320 by 200 area centred down the screen as well as across.
    /// WinQuake centres it across only.
    package var centresMenusVertically = false
    /// The 3D view's rectangle; the screen around it is covered with the back tile (SCR_TileClear).
    /// Nil when no view is drawn.
    package var viewRect: PixelRect?
    /// Draw the bar's background pictures. The Metal renderer leaves them out once to learn which pixels
    /// are background, so it can show them see-through.
    package var drawsBarBackgrounds = true
    /// The crosshair over the view, when `crosshair` is on.
    package var crosshair: CrosshairPlacement?

    package init() {}
}

/// The 2D layer over the 3D view: status bar, intermission and finale, pause picture, centred text and the
/// console. Both renderers draw it with this one type, so their 2D pixels are the same.
package struct ScreenOverlay: Sendable {
    package internal(set) var pictures: PictureLibrary
    var state = OverlayState()
    package var layout = OverlayLayout()

    package init(pictures: PictureLibrary) {
        self.pictures = pictures
    }

    /// `scr_centertime`: seconds a centred message stays up.
    static let centerTime: Float = 2
    /// `scr_printspeed`: finale characters revealed per second.
    static let finalePrintSpeed: Double = 8

    /// The status bar, console and centred text over the finished 3D view, `lineAdjust` rows of bar high.
    package mutating func draw(
        _ hud: HUDState, lineAdjust: Int, notifyTime: Double, into framebuffer: inout IndexedFramebuffer
    ) {
        consumePrintedText(hud)
        let frameTime = hud.time - (state.previousTime ?? hud.time)
        state.previousTime = hud.time
        if hud.centerPrintTime != state.centerPrintTime || hud.centerText != state.centerText {
            state.centerPrintTime = hud.centerPrintTime
            state.centerText = hud.centerText
            state.centerTimeRemaining = hud.centerText.isEmpty ? 0 : Self.centerTime
        }
        if state.console.lineWidth != (framebuffer.canvasWidth >> 3) - 2 {
            state.console.resize(toScreenWidth: framebuffer.canvasWidth)
        }
        var bar = StatusBar(pictures: pictures, hud: hud, lines: lineAdjust)
        bar.screenWidth = framebuffer.canvasWidth
        bar.screenHeight = framebuffer.canvasHeight
        bar.drawsBackgrounds = layout.drawsBarBackgrounds
        if hud.intermission == nil, let view = layout.viewRect, layout.hudStyle == .classic {
            tileClear(
                around: view, above: framebuffer.height - lineAdjust * framebuffer.overlayScale, into: &framebuffer)
        }
        if let crosshair = layout.crosshair, let view = layout.viewRect {
            // V_RenderView: Draw_Character with the '+' glyph's corner at the view's centre plus the offset.
            // The view is in screen pixels; the glyph goes on the canvas.
            let scale = framebuffer.overlayScale
            let origin = framebuffer.canvasOrigin
            let x = Int(Float((view.x + view.width / 2 - origin.x) / scale) + crosshair.x)
            let y = Int(Float((view.y + view.height / 2 - origin.y) / scale) + crosshair.y)
            if y > -8, y <= framebuffer.canvasHeight - 8 {
                framebuffer.drawCharacter(UInt8(ascii: "+"), x: x, y: y, sheet: pictures.characters)
            }
        }
        switch hud.intermission {
        case .scoreboard:
            bar.drawIntermission(into: &framebuffer)
        case .finale:
            bar.drawFinale(into: &framebuffer)
            drawCenterText(hud, frameTime: frameTime, into: &framebuffer)
        case .cutscene:
            drawCenterText(hud, frameTime: frameTime, into: &framebuffer)
        case nil:
            drawPause(hud, into: &framebuffer)
            drawCenterText(hud, frameTime: frameTime, into: &framebuffer)
            if consoleLines(hud, screenHeight: framebuffer.canvasHeight) != framebuffer.canvasHeight {
                if layout.hudStyle == .modern {
                    bar.drawModern(into: &framebuffer)
                } else {
                    bar.draw(into: &framebuffer)
                }
            }
            drawConsoleOrNotify(hud, notifyTime: notifyTime, into: &framebuffer)
        }
        drawMenu(hud.screen.menu, into: &framebuffer)
        if let rate = hud.screen.framesPerSecond { drawFrameRate(rate, into: &framebuffer) }
    }

    // `scr_showfps`, a Mac addition from later engines: the frame rate in the top right corner, over
    // everything else.
    private func drawFrameRate(_ rate: Int, into framebuffer: inout IndexedFramebuffer) {
        let text = Array("\(rate) fps".utf8)
        framebuffer.drawString(
            text, x: framebuffer.canvasWidth - 8 * (text.count + 1), y: 8, sheet: pictures.characters)
    }

    /// The console's height in this screen's rows: the client counts it out of 200.
    func consoleLines(_ hud: HUDState, screenHeight: Int) -> Int {
        Int(Int32(saturating: hud.consoleHeight * (Float(screenHeight) / 200)))
    }

    // SCR_TileClear: the back tile wherever the view and the bar leave the screen showing, in screen pixels.
    private func tileClear(around view: PixelRect, above bottom: Int, into framebuffer: inout IndexedFramebuffer) {
        guard let tile = pictures.wadPicture("backtile") else { return }
        let width = framebuffer.width
        if view.y > 0 { framebuffer.tileScreen(tile, left: 0, top: 0, right: width, bottom: view.y) }
        if view.bottom < bottom {
            framebuffer.tileScreen(tile, left: 0, top: view.bottom, right: width, bottom: bottom)
        }
        if view.x > 0 { framebuffer.tileScreen(tile, left: 0, top: view.y, right: view.x, bottom: view.bottom) }
        if view.right < width {
            framebuffer.tileScreen(tile, left: view.right, top: view.y, right: width, bottom: view.bottom)
        }
    }

    // Feeds the console every text printed since the last frame; a fresh client starts the count again.
    private mutating func consumePrintedText(_ hud: HUDState) {
        if hud.printedCount < state.printedConsumed { state.printedConsumed = 0 }
        let newCount = min(hud.printedCount - state.printedConsumed, hud.printedText.count)
        for text in hud.printedText.suffix(newCount) {
            state.console.print(text.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) }, time: hud.time)
        }
        state.printedConsumed = hud.printedCount
    }

    // SCR_DrawPause: centred in the area above the status bar.
    private func drawPause(_ hud: HUDState, into framebuffer: inout IndexedFramebuffer) {
        guard hud.isPaused, let pause = pictures.loadedPicture(at: "gfx/pause.lmp") else { return }
        framebuffer.drawPicture(
            pause, x: (framebuffer.canvasWidth - pause.width) / 2,
            y: (framebuffer.canvasHeight - 48 - pause.height) / 2)
    }

    // SCR_CheckDrawCenterString and SCR_DrawCenterString: lines of up to 40 characters, centred; during an
    // intermission the text types itself out.
    private mutating func drawCenterText(
        _ hud: HUDState, frameTime: Double, into framebuffer: inout IndexedFramebuffer
    ) {
        state.centerTimeRemaining = Float(Double(state.centerTimeRemaining) - frameTime)
        guard state.centerTimeRemaining > 0 || hud.intermission != nil else { return }
        let text = hud.centerText.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) }
        let lineCount = text.count { $0 == UInt8(ascii: "\n") } + 1
        var remaining =
            hud.intermission != nil
            ? Int(Int32(saturating: Self.finalePrintSpeed * (hud.time - hud.centerPrintTime))) : 9999
        var y = lineCount <= 4 ? Int(Int32(saturating: Double(framebuffer.canvasHeight) * 0.35)) : 48
        for line in text.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false) {
            let shown = line.prefix(40)
            var x = (framebuffer.canvasWidth - shown.count * 8) / 2
            for character in shown {
                framebuffer.drawCharacter(character, x: x, y: y, sheet: pictures.characters)
                if remaining == 0 { return }
                remaining -= 1
                x += 8
            }
            y += 8
        }
    }

    // SCR_DrawConsole: the console while it is down, otherwise the notify lines.
    private func drawConsoleOrNotify(_ hud: HUDState, notifyTime: Double, into framebuffer: inout IndexedFramebuffer) {
        if hud.consoleHeight != 0 {
            framebuffer.drawConsole(
                state.console, lines: consoleLines(hud, screenHeight: framebuffer.canvasHeight),
                background: pictures.loadedPicture(at: PictureLibrary.consoleBackground), input: hud.screen,
                sheet: pictures.characters)
        } else {
            framebuffer.drawNotifyLines(
                state.console, time: hud.time, notifyTime: notifyTime, input: hud.screen,
                lineWidth: state.console.lineWidth, sheet: pictures.characters)
        }
    }
}

extension SoftwareRenderer {
    /// The 2D layer drawn straight onto the finished 3D view.
    func drawOverlay(_ hud: HUDState, lineAdjust: Int, viewRect: PixelRect?) {
        screenOverlay.layout.viewRect = viewRect
        screenOverlay.layout.crosshair = settings.crosshair
        screenOverlay.draw(hud, lineAdjust: lineAdjust, notifyTime: settings.notifyTime, into: &framebuffer)
    }
}
