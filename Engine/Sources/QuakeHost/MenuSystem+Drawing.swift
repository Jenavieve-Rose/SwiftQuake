// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake menu.c (M_Draw, M_Main_Draw, M_SinglePlayer_Draw, M_Load_Draw, M_Save_Draw,
// M_MultiPlayer_Draw, M_Options_Draw, M_DrawSlider, M_DrawCheckbox, M_Keys_Draw, M_Help_Draw, M_Quit_Draw,
// M_DrawTextBox, M_Print, M_PrintWhite). The quit box shows the eight quit messages of the non-Windows build.
import QuakeClient
import QuakeCommands
import QuakeFoundation

extension MenuSystem {
    /// The quit messages, four lines of 24 characters for each of the eight, in order.
    ///
    /// ``quitMessage`` selects a message, and its lines are the four entries from `quitMessage * 4`.
    static let quitMessages = [
        "  Are you gonna quit    ", "  this game just like   ", "   everything else?     ", "                        ",
        " Milord, methinks that  ", "   thou art a lowly     ", " quitter. Is this true? ", "                        ",
        " Do I need to bust your ", "  face open for trying  ", "        to quit?        ", "                        ",
        " Man, I oughta smack you", "   for trying to quit!  ", "     Press Y to get     ", "      smacked out.      ",
        " Press Y to quit like a ", "   big loser in life.   ", "  Press N to stay proud ", "    and successful!     ",
        "   If you press Y to    ", "  quit, I will summon   ", "  Satan all over your   ", "      hard drive!       ",
        "  Um, Asmodeus dislikes ", " his children trying to ", " quit. Press Y to return", "   to your Tinkertoys.  ",
        "  If you quit now, I'll ", "  throw a blanket-party ", "   for you next time!   ", "                        ",
    ]

    /// Returns what to draw for the page being shown (`M_Draw`).
    ///
    /// The drawing starts with a faded game, or a full console background while the console is down, and then
    /// the page. Coordinates are in the 320 by 200 screen.
    ///
    /// ```swift
    /// input.menu = menu.drawing(
    ///     consoleIsDown: false, hostTime: time, realTime: time, variables: variables, bindings: bindings)
    /// ```
    ///
    /// - Parameters:
    ///   - consoleIsDown: Whether the console is down, so the menu is drawn over it.
    ///   - hostTime: The time that steps the spinning cursor, in seconds.
    ///   - realTime: The time that blinks the line cursors, in seconds.
    ///   - variables: The console variables the options and video pages show.
    ///   - bindings: The key bindings the keys page shows.
    /// - Returns: The drawing steps, in the order they are drawn.
    func drawing(
        consoleIsDown: Bool, hostTime: Double, realTime: Double, variables: ConsoleVariables, bindings: KeyBindings
    ) -> [MenuDrawing] {
        var steps: [MenuDrawing] = [consoleIsDown ? .consoleBackground : .fadeScreen]
        draw(page, into: &steps, hostTime: hostTime, realTime: realTime, variables: variables, bindings: bindings)
        return steps
    }

    /// Appends the drawing of one page.
    ///
    /// The quit question draws the page it came from first and its own box on top, which is why this takes
    /// the page as a parameter instead of using ``page``.
    ///
    /// - Parameters:
    ///   - page: The page to draw.
    ///   - steps: The list to append to.
    ///   - hostTime: The time that steps the spinning cursor, in seconds.
    ///   - realTime: The time that blinks the line cursors, in seconds.
    ///   - variables: The console variables the options and video pages show.
    ///   - bindings: The key bindings the keys page shows.
    private func draw(
        _ page: Page, into steps: inout [MenuDrawing], hostTime: Double, realTime: Double,
        variables: ConsoleVariables, bindings: KeyBindings
    ) {
        let spinner = "gfx/menudot\(Int(hostTime * 10) % 6 + 1).lmp"
        let blink = UInt8(12 + (Int(realTime * 4) & 1))
        switch page {
        case .main:
            Self.drawTitled(
                "gfx/ttl_main.lmp", items: "gfx/mainmenu.lmp", cursor: mainCursor, spinner: spinner, into: &steps)
        case .singlePlayer, .confirmNewGame:
            Self.drawTitled(
                "gfx/ttl_sgl.lmp", items: "gfx/sp_menu.lmp", cursor: singlePlayerCursor, spinner: spinner, into: &steps)
            if page == .confirmNewGame {
                Self.drawTextBox(x: 56, y: 76, width: 24, lines: 2, into: &steps)
                Self.print(" Are you sure you want  ", x: 64, y: 84, into: &steps)
                Self.print("  to start a new game?  ", x: 64, y: 92, into: &steps)
            }
        case .load, .save:
            drawSlots(isLoading: page == .load, blink: blink, into: &steps)
        case .multiplayer:
            Self.drawTitled(
                "gfx/p_multi.lmp", items: "gfx/mp_menu.lmp", cursor: multiplayerCursor, spinner: spinner, into: &steps)
            Self.print("No Communications Available", x: 160 - 27 * 4, y: 148, white: true, into: &steps)
        case .options:
            drawOptions(into: &steps, realTime: realTime, variables: variables)
        case .video:
            drawVideo(into: &steps, realTime: realTime, variables: variables, kind: videoMenuKind)
        case .keys:
            drawKeys(into: &steps, realTime: realTime, bindings: bindings)
        case .help:
            steps.append(.picture("gfx/help\(helpPage).lmp", x: 0, y: 0))
        case .quit:
            if let pageBeforeQuit {
                draw(
                    pageBeforeQuit, into: &steps, hostTime: hostTime, realTime: realTime, variables: variables,
                    bindings: bindings)
            }
            drawQuitQuestion(into: &steps)
        }
    }

    /// Appends the load or save page: the title, each slot's title and the blinking cursor (`M_Load_Draw`,
    /// `M_Save_Draw`).
    ///
    /// - Parameters:
    ///   - isLoading: Whether this is the load page rather than the save page.
    ///   - blink: The character of the blinking cursor.
    ///   - steps: The list to append to.
    private func drawSlots(isLoading: Bool, blink: UInt8, into steps: inout [MenuDrawing]) {
        steps.append(.centredPicture(isLoading ? "gfx/p_load.lmp" : "gfx/p_save.lmp", y: 4))
        for (slot, title) in slotTitles.enumerated() {
            Self.print(title ?? Self.unusedSlot, x: 16, y: 32 + 8 * slot, into: &steps)
        }
        steps.append(.character(blink, x: 8, y: 32 + loadCursor * 8))
    }

    /// Appends the quit question: one of the eight messages in a box (`M_Quit_Draw`).
    ///
    /// - Parameter steps: The list to append to.
    private func drawQuitQuestion(into steps: inout [MenuDrawing]) {
        Self.drawTextBox(x: 56, y: 76, width: 24, lines: 4, into: &steps)
        for line in 0..<4 {
            Self.print(Self.quitMessages[quitMessage * 4 + line], x: 64, y: 84 + 8 * line, into: &steps)
        }
    }

    /// Appends the plaque, a centred title, the item picture and the spinning cursor beside the chosen item.
    ///
    /// - Parameters:
    ///   - title: The title picture, which is centred.
    ///   - items: The picture of the item names.
    ///   - cursor: The chosen item, counting from 0; items are 20 lines apart.
    ///   - spinner: The picture of the spinning cursor.
    ///   - steps: The list to append to.
    private static func drawTitled(
        _ title: String, items: String, cursor: Int, spinner: String, into steps: inout [MenuDrawing]
    ) {
        steps.append(.maskedPicture("gfx/qplaque.lmp", x: 16, y: 4))
        steps.append(.centredPicture(title, y: 4))
        steps.append(.maskedPicture(items, x: 72, y: 32))
        steps.append(.maskedPicture(spinner, x: 54, y: 32 + cursor * 20))
    }

    /// Appends the options page: its sixteen labels, the five sliders, the on and off settings and the cursor
    /// (`M_Options_Draw`).
    ///
    /// - Parameters:
    ///   - steps: The list to append to.
    ///   - realTime: The time that blinks the cursor, in seconds.
    ///   - variables: The console variables the sliders and settings show.
    private func drawOptions(into steps: inout [MenuDrawing], realTime: Double, variables: ConsoleVariables) {
        func number(_ name: String) -> Float { QuakeNumber.value(of: variables.value(named: name) ?? "0") }
        steps.append(.maskedPicture("gfx/qplaque.lmp", x: 16, y: 4))
        steps.append(.centredPicture("gfx/p_option.lmp", y: 4))
        let labels = [
            "    Customize controls", "         Go to console", "     Reset to defaults", "           Screen size",
            "            Brightness", "           Mouse Speed", "       CD Music Volume", "          Sound Volume",
            "            Always Run", "          Invert Mouse", "            Lookspring", "            Lookstrafe",
            "   Mouse Wheel Weapons", "             Crosshair", "         Spatial Sound", "         Video Options",
        ]
        for (line, label) in labels.enumerated() { Self.print(label, x: 16, y: 32 + 8 * line, into: &steps) }
        let sliders = [
            (number("viewsize") - 30) / 90, (1 - number("gamma")) / 0.5, (number("sensitivity") - 1) / 10,
            number("bgmvolume"), number("volume"),
        ]
        for (index, range) in sliders.enumerated() {
            Self.drawSlider(x: 220, y: 56 + 8 * index, range: range, into: &steps)
        }
        let checks = [
            number("cl_forwardspeed") > 200, number("m_pitch") < 0, number("lookspring") != 0,
            number("lookstrafe") != 0, number("cl_wheelweapons") != 0, number("crosshair") != 0,
            number("snd_spatial") != 0,
        ]
        for (index, isOn) in checks.enumerated() {
            Self.print(isOn ? "on" : "off", x: 220, y: 96 + 8 * index, into: &steps)
        }
        steps.append(.character(UInt8(12 + (Int(realTime * 4) & 1)), x: 200, y: 32 + optionsCursor * 8))
    }

    /// Appends the keys page: each action's name and the first two keys bound to it (`M_Keys_Draw`).
    ///
    /// An action with no key shows `???`. While a key is being grabbed the cursor is `=` and does not blink.
    ///
    /// - Parameters:
    ///   - steps: The list to append to.
    ///   - realTime: The time that blinks the cursor, in seconds.
    ///   - bindings: The key bindings to look the keys up in.
    private func drawKeys(into steps: inout [MenuDrawing], realTime: Double, bindings: KeyBindings) {
        steps.append(.centredPicture("gfx/ttl_cstm.lmp", y: 4))
        if isGrabbingKey {
            Self.print("Press a key or button for this action", x: 12, y: 32, into: &steps)
        } else {
            Self.print("Enter to change, backspace to clear", x: 18, y: 32, into: &steps)
        }
        for (line, action) in Self.bindableActions.enumerated() {
            let y = 48 + 8 * line
            Self.print(action.name, x: 16, y: y, into: &steps)
            let keys = Self.keys(boundTo: action.command, in: bindings)
            guard let first = keys.first else {
                Self.print("???", x: 140, y: y, into: &steps)
                continue
            }
            Self.print(first.name, x: 140, y: y, into: &steps)
            if keys.count > 1 {
                let width = first.name.utf8.count * 8
                Self.print("or", x: 140 + width + 8, y: y, into: &steps)
                Self.print(keys[1].name, x: 140 + width + 32, y: y, into: &steps)
            }
        }
        let cursor = isGrabbingKey ? UInt8(ascii: "=") : UInt8(12 + (Int(realTime * 4) & 1))
        steps.append(.character(cursor, x: 130, y: 48 + keysCursor * 8))
    }

    /// Appends a slider: ten bar characters between two ends, with the knob placed by `range`
    /// (`M_DrawSlider`).
    ///
    /// - Parameters:
    ///   - x: The left edge of the bar, in screen pixels.
    ///   - y: The top of the slider, in screen pixels.
    ///   - range: The knob's place from 0 at the left end to 1 at the right; values outside are clamped.
    ///   - steps: The list to append to.
    static func drawSlider(x: Int, y: Int, range: Float, into steps: inout [MenuDrawing]) {
        let range = min(max(range, 0), 1)
        steps.append(.character(128, x: x - 8, y: y))
        for index in 0..<10 { steps.append(.character(129, x: x + index * 8, y: y)) }
        steps.append(.character(130, x: x + 80, y: y))
        steps.append(.character(131, x: x + Int(Float(9 * 8) * range), y: y))
    }

    /// Appends the box pictures around `width` by `lines` characters (`M_DrawTextBox`).
    ///
    /// - Parameters:
    ///   - x: The left edge of the box, in screen pixels.
    ///   - y: The top of the box, in screen pixels.
    ///   - width: The width of the inside, in characters; the middle is drawn two characters at a time.
    ///   - lines: The height of the inside, in lines of 8 pixels.
    ///   - steps: The list to append to.
    static func drawTextBox(x: Int, y: Int, width: Int, lines: Int, into steps: inout [MenuDrawing]) {
        func column(_ x: Int, top: String, middle: (Int) -> String, bottom: String) {
            steps.append(.maskedPicture(top, x: x, y: y))
            for line in 0..<lines { steps.append(.maskedPicture(middle(line), x: x, y: y + 8 * (line + 1))) }
            steps.append(.maskedPicture(bottom, x: x, y: y + 8 * (lines + 1)))
        }
        column(x, top: "gfx/box_tl.lmp", middle: { _ in "gfx/box_ml.lmp" }, bottom: "gfx/box_bl.lmp")
        var columnX = x + 8
        var remaining = width
        while remaining > 0 {
            column(
                columnX, top: "gfx/box_tm.lmp", middle: { $0 >= 1 ? "gfx/box_mm2.lmp" : "gfx/box_mm.lmp" },
                bottom: "gfx/box_bm.lmp")
            remaining -= 2
            columnX += 16
        }
        column(columnX, top: "gfx/box_tr.lmp", middle: { _ in "gfx/box_mr.lmp" }, bottom: "gfx/box_br.lmp")
    }

    /// Appends the characters of `text` in a row (`M_Print`, `M_PrintWhite`).
    ///
    /// The default is the brown character set, which is the white one plus 128.
    ///
    /// - Parameters:
    ///   - text: The text, one byte for each 8-pixel character.
    ///   - x: The left edge of the first character, in screen pixels.
    ///   - y: The top of the row, in screen pixels.
    ///   - white: Whether to use the white set instead of the brown one.
    ///   - steps: The list to append to.
    static func print(_ text: String, x: Int, y: Int, white: Bool = false, into steps: inout [MenuDrawing]) {
        for (index, byte) in text.utf8.enumerated() {
            steps.append(.character(white ? byte : byte | 128, x: x + 8 * index, y: y))
        }
    }
}
