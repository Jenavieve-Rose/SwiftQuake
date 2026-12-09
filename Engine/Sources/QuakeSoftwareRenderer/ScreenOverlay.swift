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

/// The 2D layer over the 3D view: status bar, intermission and finale, pause picture, centred text and the
/// console. Both renderers draw it with this one type, so their 2D pixels are the same.
package struct ScreenOverlay: Sendable {
    package internal(set) var pictures: PictureLibrary
    var state = OverlayState()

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
        let bar = StatusBar(pictures: pictures, hud: hud, lines: lineAdjust)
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
            if hud.consoleHeight != Float(ViewProjection.screenHeight) { bar.draw(into: &framebuffer) }
            drawConsoleOrNotify(hud, notifyTime: notifyTime, into: &framebuffer)
        }
        drawMenu(hud.screen.menu, into: &framebuffer)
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
            pause, x: (framebuffer.width - pause.width) / 2, y: (framebuffer.height - 48 - pause.height) / 2)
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
    private func drawConsoleOrNotify(_ hud: HUDState, notifyTime: Double, into framebuffer: inout IndexedFramebuffer) {
        if hud.consoleHeight != 0 {
            framebuffer.drawConsole(
                state.console, lines: Int(Int32(saturating: hud.consoleHeight)),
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
    func drawOverlay(_ hud: HUDState, lineAdjust: Int) {
        screenOverlay.draw(hud, lineAdjust: lineAdjust, notifyTime: settings.notifyTime, into: &framebuffer)
    }
}
