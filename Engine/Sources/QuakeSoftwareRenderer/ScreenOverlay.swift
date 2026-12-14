// SPDX-License-Identifier: GPL-2.0-or-later
// The 2D layer follows id Software's WinQuake screen.c (SCR_UpdateScreen after V_RenderView, SCR_DrawPause,
// SCR_CheckDrawCenterString, SCR_DrawCenterString, SCR_DrawConsole) in the same order.
import QuakeAssets
import QuakeClient
import QuakeFoundation

/// The 2D layer's state carried between frames: console text and the centre-print countdown.
///
/// ``ScreenOverlay`` owns one value. Everything else the layer draws comes from the client's `HUDState`
/// each frame; this holds only what has to outlive a frame: the console's scrollback, how much of the
/// client's printed text has been fed to it, and the countdown for the centred message.
///
/// ```swift
/// var state = OverlayState()
/// state.console.resize(toScreenWidth: screen.width)
/// ```
struct OverlayState: Sendable {
    /// The console's text and notify lines.
    var console = ConsoleText()

    /// How many of the client's printed texts are already in `console`.
    var printedConsumed = 0

    /// `scr_centertime_off`, counted down by the frame time while the centred text shows.
    var centerTimeRemaining: Float = 0

    /// The client's time stamp for the centred text last seen, to notice when a new one arrives.
    ///
    /// It is -1 before any text has been seen.
    var centerPrintTime: Double = -1

    /// The centred text last seen from the client.
    var centerText = ""

    /// The client's time at the previous frame, or `nil` before the first, to work out the frame time.
    var previousTime: Double?
}

/// How the status bar is drawn.
///
/// The software renderer always draws WinQuake's bar; the Metal renderer can also draw vkQuake's
/// alternatives (`scr_style`, `scr_sbaralpha`). The style is set on ``OverlayLayout/hudStyle``.
///
/// ```swift
/// overlay.layout.hudStyle = .modern
/// let fills = overlay.layout.hudStyle.viewFillsScreen  // true
/// ```
public enum HUDStyle: Int, Sendable, CaseIterable {
    /// WinQuake's bar and inventory, the view shrunk above them.
    case classic

    /// The same bar with see-through backgrounds over a full-height view (`scr_sbaralpha` below 1).
    case translucent

    /// vkQuake's modern HUD: health and armour at the bottom left, ammunition at the bottom right and the
    /// weapons down the right edge, over a full-height view.
    case modern

    /// A Boolean value that indicates whether the 3D view fills the screen behind the HUD rather than
    /// stopping above the bar.
    public var viewFillsScreen: Bool { self != .classic }
}

/// Where the 2D layer puts things on a screen that may be wider or taller than 320 by 200.
///
/// A renderer sets the layout before each call to ``ScreenOverlay/draw(_:lineAdjust:notifyTime:into:)``:
/// the style of the status bar, where the 3D view and crosshair are, and the options the Metal renderer
/// uses to tell the bar's background pixels apart.
///
/// ```swift
/// overlay.layout.viewRect = viewRect
/// overlay.layout.crosshair = settings.crosshair
/// ```
package struct OverlayLayout: Sendable, Equatable {
    /// How the status bar is drawn; ``HUDStyle/classic`` by default.
    package var hudStyle = HUDStyle.classic

    /// A Boolean value that indicates whether the menus' 320 by 200 area is centred down the screen as well
    /// as across, as vkQuake's `CANVAS_MENU` does.
    ///
    /// WinQuake centres it across only.
    package var centresMenusVertically = false
    /// The 3D view's rectangle; the screen around it is covered with the back tile (SCR_TileClear).
    ///
    /// Nil when no view is drawn.
    package var viewRect: PixelRect?
    /// A Boolean value that indicates whether the status bar's background pictures are drawn.
    ///
    /// The Metal renderer leaves them out once to learn which pixels are background, so it can show them
    /// see-through.
    package var drawsBarBackgrounds = true
    /// The crosshair over the view, when `crosshair` is on.
    package var crosshair: CrosshairPlacement?

    /// Creates a layout with the classic status bar, no view rectangle and no crosshair.
    package init() {}
}

/// The 2D layer over the 3D view: status bar, intermission and finale, pause picture, centred text and the
/// console.
///
/// Both renderers draw it with this one type, so their 2D pixels are the same.
///
/// A renderer makes one overlay when it loads its assets, keeps it for its lifetime, and each frame sets
/// ``layout`` and calls ``draw(_:lineAdjust:notifyTime:into:)`` after the 3D view is finished. The layer is
/// drawn in WinQuake's order: tile clear around the view, crosshair, pause, centred text, status bar,
/// console or notify lines, then the menu, then the frame rate. ``pictures`` holds the artwork it draws and
/// ``state`` what it remembers between frames.
///
/// ```swift
/// var overlay = ScreenOverlay(pictures: try PictureLibrary(assets: assets))
/// overlay.layout.viewRect = viewRect
/// overlay.draw(hud, lineAdjust: lineAdjust, notifyTime: 3, into: &framebuffer)
/// ```
package struct ScreenOverlay: Sendable {
    /// The pictures, fonts and tiles the layer draws with, loaded from the game's assets.
    package internal(set) var pictures: PictureLibrary

    /// What the layer remembers between frames.
    var state = OverlayState()

    /// Where the status bar, view and crosshair go this frame.
    package var layout = OverlayLayout()

    /// Creates an overlay that draws with `pictures`.
    ///
    /// - Parameter pictures: The artwork the overlay draws, loaded from the game's assets.
    package init(pictures: PictureLibrary) {
        self.pictures = pictures
    }

    /// `scr_centertime`: seconds a centred message stays up.
    static let centerTime: Float = 2
    /// `scr_printspeed`: finale characters revealed per second.
    static let finalePrintSpeed: Double = 8

    /// Draws the status bar, console and centred text over the finished 3D view.
    ///
    /// The layer follows WinQuake's order after V_RenderView. It first feeds the console the text printed
    /// since the last frame and starts the centre-print countdown when new text arrives. During an
    /// intermission it draws the scoreboard, finale or cutscene text instead of the bar and console. The
    /// menu and the frame rate (when `hud.screen.framesPerSecond` is set) go on top.
    ///
    /// ```swift
    /// screenOverlay.draw(hud, lineAdjust: lineAdjust, notifyTime: settings.notifyTime, into: &framebuffer)
    /// ```
    ///
    /// - Parameters:
    ///   - hud: What the client wants shown this frame: the player's status, console, centred text, pause
    ///     and menu.
    ///   - lineAdjust: How many rows of the screen the status bar takes, in canvas rows.
    ///   - notifyTime: How long a notify line stays on screen, in seconds.
    ///   - framebuffer: The indexed framebuffer holding the finished 3D view, drawn into in place.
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

    /// Draws the frame rate in the top right corner, over everything else.
    ///
    /// This is `scr_showfps`, a Mac addition from later engines.
    ///
    /// - Parameters:
    ///   - rate: The frames per second to show.
    ///   - framebuffer: The indexed framebuffer to draw into.
    private func drawFrameRate(_ rate: Int, into framebuffer: inout IndexedFramebuffer) {
        let text = Array("\(rate) fps".utf8)
        framebuffer.drawString(
            text, x: framebuffer.canvasWidth - 8 * (text.count + 1), y: 8, sheet: pictures.characters)
    }

    /// Returns the console's height in this screen's rows.
    ///
    /// The client counts the height out of 200 rows, the height of WinQuake's screen, so it is scaled by
    /// `screenHeight / 200`. A result equal to `screenHeight` means the console covers the whole screen
    /// and the status bar isn't drawn.
    ///
    /// - Parameters:
    ///   - hud: The frame's HUD state, whose `consoleHeight` is the console's height out of 200.
    ///   - screenHeight: The canvas height in rows.
    /// - Returns: The console's height in canvas rows; 0 when the console is closed.
    func consoleLines(_ hud: HUDState, screenHeight: Int) -> Int {
        Int(Int32(saturating: hud.consoleHeight * (Float(screenHeight) / 200)))
    }

    /// Tiles the back picture wherever the view and the bar leave the screen showing, as SCR_TileClear does.
    ///
    /// The four strips are above, below, left of and right of `view`. Nothing is drawn if the `backtile`
    /// picture isn't in the WAD.
    ///
    /// - Parameters:
    ///   - view: The 3D view's rectangle, in screen pixels.
    ///   - bottom: The screen row where the status bar starts, in screen pixels.
    ///   - framebuffer: The indexed framebuffer to draw into.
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

    /// Feeds the console every text printed since the last frame.
    ///
    /// A client that has printed fewer texts than were already consumed is a fresh one, so the count
    /// starts again from zero.
    ///
    /// - Parameter hud: The frame's HUD state, with the client's printed texts and their running count.
    private mutating func consumePrintedText(_ hud: HUDState) {
        if hud.printedCount < state.printedConsumed { state.printedConsumed = 0 }
        let newCount = min(hud.printedCount - state.printedConsumed, hud.printedText.count)
        for text in hud.printedText.suffix(newCount) {
            state.console.print(text.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) }, time: hud.time)
        }
        state.printedConsumed = hud.printedCount
    }

    /// Draws the pause picture while the game is paused, as SCR_DrawPause does.
    ///
    /// The picture is centred in the area above the status bar.
    ///
    /// - Parameters:
    ///   - hud: The frame's HUD state; the picture shows only when `isPaused` is set.
    ///   - framebuffer: The indexed framebuffer to draw into.
    private func drawPause(_ hud: HUDState, into framebuffer: inout IndexedFramebuffer) {
        guard hud.isPaused, let pause = pictures.loadedPicture(at: "gfx/pause.lmp") else { return }
        framebuffer.drawPicture(
            pause, x: (framebuffer.canvasWidth - pause.width) / 2,
            y: (framebuffer.canvasHeight - 48 - pause.height) / 2)
    }

    /// Draws the centred message, as SCR_CheckDrawCenterString and SCR_DrawCenterString do.
    ///
    /// Lines are up to 40 characters and centred. The message stays up for ``centerTime`` seconds, counted
    /// down by `frameTime`; during an intermission it stays up and types itself out at
    /// ``finalePrintSpeed`` characters a second. Text of four lines or fewer starts at 35 per cent of the
    /// canvas height, longer text at row 48.
    ///
    /// - Parameters:
    ///   - hud: The frame's HUD state, with the text and the time it arrived.
    ///   - frameTime: The time since the previous frame, in seconds.
    ///   - framebuffer: The indexed framebuffer to draw into.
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

    /// Draws the console while it is down, otherwise the notify lines, as SCR_DrawConsole does.
    ///
    /// - Parameters:
    ///   - hud: The frame's HUD state; a non-zero `consoleHeight` means the console is down.
    ///   - notifyTime: How long a notify line stays on screen, in seconds.
    ///   - framebuffer: The indexed framebuffer to draw into.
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
    /// Draws the 2D layer straight onto the finished 3D view.
    ///
    /// It gives the overlay this frame's view rectangle and crosshair, then draws it into the renderer's
    /// framebuffer with the renderer's notify time.
    ///
    /// ```swift
    /// drawOverlay(hud, lineAdjust: lineAdjust, viewRect: viewRect)
    /// ```
    ///
    /// - Parameters:
    ///   - hud: What the client wants shown this frame.
    ///   - lineAdjust: How many rows of the screen the status bar takes, in canvas rows.
    ///   - viewRect: The 3D view's rectangle in screen pixels, or `nil` when no view is drawn.
    func drawOverlay(_ hud: HUDState, lineAdjust: Int, viewRect: PixelRect?) {
        screenOverlay.layout.viewRect = viewRect
        screenOverlay.layout.crosshair = settings.crosshair
        screenOverlay.draw(hud, lineAdjust: lineAdjust, notifyTime: settings.notifyTime, into: &framebuffer)
    }
}
