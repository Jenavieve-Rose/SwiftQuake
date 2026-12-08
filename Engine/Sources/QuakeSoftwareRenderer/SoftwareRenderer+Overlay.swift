// SPDX-License-Identifier: GPL-2.0-or-later
// The 2D layer follows id Software's WinQuake screen.c (SCR_UpdateScreen after V_RenderView, SCR_DrawPause,
// SCR_CheckDrawCenterString, SCR_DrawCenterString, SCR_DrawConsole) in the same order.
import QuakeAssets
import QuakeClient
import QuakeFoundation

/// The 2D layer's state carried between frames: console text and the centre-print countdown.
struct OverlayState {
    var console = ConsoleText()
    /// How many of the client's printed texts are already in `console`.
    var printedConsumed = 0
    /// `scr_centertime_off`, counted down by the frame time while the centred text shows.
    var centerTimeRemaining: Float = 0
    var centerPrintTime: Double = -1
    var centerText = ""
    var previousTime: Double?
}

extension SoftwareRenderer {
    /// `scr_centertime`: seconds a centred message stays up.
    static let centerTime: Float = 2
    /// `scr_printspeed`: finale characters revealed per second.
    static let finalePrintSpeed: Double = 8

    /// The status bar, console and centred text over the finished 3D view.
    func drawOverlay(_ hud: HUDState, lineAdjust: Int) {
        consumePrintedText(hud)
        let frameTime = hud.time - (overlay.previousTime ?? hud.time)
        overlay.previousTime = hud.time
        if hud.centerPrintTime != overlay.centerPrintTime || hud.centerText != overlay.centerText {
            overlay.centerPrintTime = hud.centerPrintTime
            overlay.centerText = hud.centerText
            overlay.centerTimeRemaining = hud.centerText.isEmpty ? 0 : Self.centerTime
        }
        let bar = StatusBar(pictures: pictures, hud: hud, lines: lineAdjust)
        switch hud.intermission {
        case .scoreboard:
            bar.drawIntermission(into: &framebuffer)
        case .finale:
            bar.drawFinale(into: &framebuffer)
            drawCenterText(hud, frameTime: frameTime)
        case .cutscene:
            drawCenterText(hud, frameTime: frameTime)
        case nil:
            drawPause(hud)
            drawCenterText(hud, frameTime: frameTime)
            if hud.consoleHeight != Float(ViewProjection.screenHeight) { bar.draw(into: &framebuffer) }
            drawConsoleOrNotify(hud)
        }
    }

    // Feeds the console every text printed since the last frame; a fresh client starts the count again.
    private func consumePrintedText(_ hud: HUDState) {
        if hud.printedCount < overlay.printedConsumed { overlay.printedConsumed = 0 }
        let newCount = min(hud.printedCount - overlay.printedConsumed, hud.printedText.count)
        for text in hud.printedText.suffix(newCount) {
            overlay.console.print(text.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) }, time: hud.time)
        }
        overlay.printedConsumed = hud.printedCount
    }

    // SCR_DrawPause: centred in the area above the status bar.
    private func drawPause(_ hud: HUDState) {
        guard hud.isPaused, let pause = pictures.loadedPicture(at: "gfx/pause.lmp") else { return }
        framebuffer.drawPicture(
            pause, x: (framebuffer.width - pause.width) / 2, y: (framebuffer.height - 48 - pause.height) / 2)
    }

    // SCR_CheckDrawCenterString and SCR_DrawCenterString: lines of up to 40 characters, centred; during an
    // intermission the text types itself out.
    private func drawCenterText(_ hud: HUDState, frameTime: Double) {
        overlay.centerTimeRemaining = Float(Double(overlay.centerTimeRemaining) - frameTime)
        guard overlay.centerTimeRemaining > 0 || hud.intermission != nil else { return }
        let text = hud.centerText.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) }
        let lineCount = text.count { $0 == UInt8(ascii: "\n") } + 1
        var remaining =
            hud.intermission != nil
            ? Int(Int32(saturating: Self.finalePrintSpeed * (hud.time - hud.centerPrintTime))) : 9999
        var y = lineCount <= 4 ? Int(Int32(saturating: Double(framebuffer.height) * 0.35)) : 48
        for line in text.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false) {
            let shown = line.prefix(40)
            var x = (framebuffer.width - shown.count * 8) / 2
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
    private func drawConsoleOrNotify(_ hud: HUDState) {
        if hud.consoleHeight != 0 {
            framebuffer.drawConsole(
                overlay.console, lines: Int(Int32(saturating: hud.consoleHeight)),
                background: pictures.loadedPicture(at: PictureLibrary.consoleBackground), sheet: pictures.characters)
        } else {
            framebuffer.drawNotifyLines(
                overlay.console, time: hud.time, notifyTime: settings.notifyTime, sheet: pictures.characters)
        }
    }
}
