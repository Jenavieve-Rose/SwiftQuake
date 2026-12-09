// SPDX-License-Identifier: GPL-2.0-or-later
// The software video menu follows id Software's WinQuake vid_win.c (VID_MenuDraw, VID_MenuKey, the five-second
// test in VID_Update), with two SwiftQuake additions: a display-matched 4:3 mode and `H` for the HUD scale. The
// Metal page is SwiftQuake's own, drawn the way menu.c draws the options menu, with
// the display choices vkQuake offers (scr_style, scr_sbaralpha, the resolution and fullscreen settings).
import Foundation
import QuakeClient
import QuakeCommands
import QuakeFoundation

extension MenuSystem {
    /// `VID_ROW_SIZE`: modes per row.
    static let videoRowSize = 3
    /// `MODE_AREA_HEIGHT`: rows from the mode list's top to the help text.
    static let videoModeAreaHeight = 11
    /// The Metal page's lines.
    static let metalVideoLineCount = 6

    // MARK: Keys

    mutating func pressVideo(
        _ key: Key, context: MenuContext, interpreter: inout CommandInterpreter, effects: inout Effects
    ) {
        if videoMenuKind == .metal {
            pressMetalVideo(key, context: context, interpreter: &interpreter, effects: &effects)
        } else {
            pressSoftwareVideo(key, context: context, interpreter: interpreter, effects: &effects)
        }
    }

    // VID_MenuKey.
    private mutating func pressSoftwareVideo(
        _ key: Key, context: MenuContext, interpreter: CommandInterpreter, effects: inout Effects
    ) {
        guard videoTest == nil else { return }
        let count = VideoMode.all.count
        let row = Self.videoRowSize
        switch key {
        case .escape:
            effects.sounds.append("misc/menu1.wav")
            open(.options, context: context)
        case .leftArrow:
            effects.sounds.append("misc/menu1.wav")
            videoCursor = (videoCursor / row) * row + (videoCursor + 2) % row
            if videoCursor >= count { videoCursor = count - 1 }
        case .rightArrow:
            effects.sounds.append("misc/menu1.wav")
            videoCursor = (videoCursor / row) * row + (videoCursor + 4) % row
            if videoCursor >= count { videoCursor = (videoCursor / row) * row }
        case .upArrow:
            effects.sounds.append("misc/menu1.wav")
            videoCursor -= row
            if videoCursor < 0 {
                videoCursor += (count + row - 1) / row * row
                while videoCursor >= count { videoCursor -= row }
            }
        case .downArrow:
            effects.sounds.append("misc/menu1.wav")
            videoCursor += row
            if videoCursor >= count {
                videoCursor -= (count + row - 1) / row * row
                while videoCursor < 0 { videoCursor += row }
            }
        case .enter:
            effects.sounds.append("misc/menu1.wav")
            effects.commands = ["vid_mode \(videoCursor)\n"]
        default:
            switch key.number {
            case UInt8(ascii: "t"), UInt8(ascii: "T"):
                effects.sounds.append("misc/menu1.wav")
                videoTest = VideoTest(
                    previousMode: Self.currentMode(interpreter.variables), testedMode: videoCursor, endTime: nil)
                effects.commands = ["vid_mode \(videoCursor)\n"]
            case UInt8(ascii: "d"), UInt8(ascii: "D"):
                effects.sounds.append("misc/menu1.wav")
                effects.commands = ["_vid_default_mode_win \(Self.currentMode(interpreter.variables))\n"]
            case UInt8(ascii: "h"), UInt8(ascii: "H"):
                // SwiftQuake's own: `sw_hudscale` steps 1, 2 … 8, then auto (0), then back to 1.
                effects.sounds.append("misc/menu3.wav")
                let scale = Int(QuakeNumber.value(of: interpreter.variables.value(named: "sw_hudscale") ?? "1"))
                effects.commands = ["sw_hudscale \(Self.nextHUDScale(after: scale))\n"]
            default: break
            }
        }
    }

    /// VID_Update's test check: five seconds after `T`, the mode in use before goes back.
    mutating func updateVideoTest(realTime: Double) -> [String] {
        guard var test = videoTest else { return [] }
        guard let end = test.endTime else {
            test.endTime = realTime + 5
            videoTest = test
            return []
        }
        guard realTime >= end else { return [] }
        videoTest = nil
        return ["vid_mode \(test.previousMode)\n"]
    }

    /// The software HUD scale after `scale` in the menu's cycle: 1 to 8, then auto.
    static func nextHUDScale(after scale: Int) -> Int {
        switch scale {
        case 0: 1
        case 8...: 0
        default: max(scale, 0) + 1
        }
    }

    /// How the menu names a software HUD scale.
    static func hudScaleName(_ scale: Int) -> String {
        scale <= 0 ? "auto" : scale == 1 ? "1x (original)" : "\(scale)x"
    }

    static func currentMode(_ variables: ConsoleVariables) -> Int {
        func number(_ name: String) -> Float { QuakeNumber.value(of: variables.value(named: name) ?? "-1") }
        return VideoMode.current(modeVariable: number("vid_mode"), defaultVariable: number("_vid_default_mode_win"))
    }

    private mutating func pressMetalVideo(
        _ key: Key, context: MenuContext, interpreter: inout CommandInterpreter, effects: inout Effects
    ) {
        switch key {
        case .escape: open(.options, context: context)
        case .upArrow, .downArrow:
            Self.move(&videoCursor, by: key == .downArrow ? 1 : -1, count: Self.metalVideoLineCount, effects: &effects)
        case .leftArrow: adjustMetalVideo(by: -1, interpreter: &interpreter, effects: &effects)
        case .rightArrow, .enter: adjustMetalVideo(by: 1, interpreter: &interpreter, effects: &effects)
        default: break
        }
    }

    private mutating func adjustMetalVideo(
        by step: Int, interpreter: inout CommandInterpreter, effects: inout Effects
    ) {
        effects.sounds.append("misc/menu3.wav")
        let variables = interpreter.variables
        func number(_ name: String) -> Float { QuakeNumber.value(of: variables.value(named: name) ?? "0") }
        func set(_ name: String, _ value: String) { interpreter.setVariable(named: name, to: value) }
        switch videoCursor {
        case 0: set("vid_fullscreen", number("vid_fullscreen") != 0 ? "0" : "1")
        case 1: set("vid_fill", number("vid_fill") != 0 ? "0" : "1")
        case 2: set("r_resolution", String(MetalResolutionChoice.step(Int(number("r_resolution")), by: step)))
        case 3: set("scr_hudstyle", String((Int(number("scr_hudstyle")) + 3 + step) % 3))
        case 4: set("scr_hudscale", String((Int(number("scr_hudscale")) + 9 + step) % 9))
        case 5:
            let alpha = min(max(number("scr_sbaralpha") + Float(step) * 0.1, 0), 1)
            set("scr_sbaralpha", String(format: "%f", Double(alpha)))
        default: break
        }
    }

    // MARK: Drawing

    func drawVideo(
        into steps: inout [MenuDrawing], realTime: Double, variables: ConsoleVariables, kind: VideoMenuKind
    ) {
        if kind == .metal {
            drawMetalVideo(into: &steps, realTime: realTime, variables: variables)
        } else {
            drawSoftwareVideo(into: &steps, realTime: realTime, variables: variables)
        }
    }

    // VID_MenuDraw.
    private func drawSoftwareVideo(into steps: inout [MenuDrawing], realTime: Double, variables: ConsoleVariables) {
        steps.append(.centredPicture("gfx/vidmodes.lmp", y: 4))
        let current = Self.currentMode(variables)
        Self.print("Windowed Modes", x: 13 * 8, y: 36, into: &steps)
        var column = 16
        var row = 36 + 2 * 8
        for index in 0..<VideoMode.windowedCount {
            Self.print(VideoMode.all[index].name, x: column, y: row, white: index == current, into: &steps)
            column += 13 * 8
        }
        Self.print("Fullscreen Modes", x: 12 * 8, y: 36 + 4 * 8, into: &steps)
        column = 16
        row = 36 + 6 * 8
        for index in VideoMode.windowedCount..<VideoMode.all.count {
            Self.print(VideoMode.all[index].name, x: column, y: row, white: index == current, into: &steps)
            column += 13 * 8
            if (index - VideoMode.windowedCount) % Self.videoRowSize == Self.videoRowSize - 1 {
                column = 16
                row += 8
            }
        }
        let bottom = 36 + Self.videoModeAreaHeight * 8
        if let test = videoTest {
            Self.print("TESTING \(VideoMode.all[test.testedMode].name)", x: 13 * 8, y: bottom + 8 * 4, into: &steps)
            Self.print("Please wait 5 seconds...", x: 9 * 8, y: bottom + 8 * 6, into: &steps)
            return
        }
        Self.print("Press Enter to set mode", x: 9 * 8, y: bottom + 8, into: &steps)
        Self.print("T to test mode for 5 seconds", x: 6 * 8, y: bottom + 8 * 3, into: &steps)
        Self.print("D to set default: \(VideoMode.all[current].longName)", x: 2 * 8, y: bottom + 8 * 5, into: &steps)
        let fallback = Int(QuakeNumber.value(of: variables.value(named: "_vid_default_mode_win") ?? "3"))
        let defaultMode = VideoMode.all.indices.contains(fallback) ? fallback : VideoMode.defaultMode
        Self.print(
            "Current default: \(VideoMode.all[defaultMode].longName)", x: 3 * 8, y: bottom + 8 * 6, into: &steps)
        let hudScale = Int(QuakeNumber.value(of: variables.value(named: "sw_hudscale") ?? "1"))
        let hudLine = "H for HUD scale: \(Self.hudScaleName(hudScale))"
        Self.print(hudLine, x: (40 - hudLine.count) / 2 * 8, y: bottom + 8 * 7, into: &steps)
        Self.print("Esc to exit", x: 15 * 8, y: bottom + 8 * 8, into: &steps)
        var cursorRow = 36 + 2 * 8 + (videoCursor / Self.videoRowSize) * 8
        if videoCursor >= VideoMode.windowedCount { cursorRow += 3 * 8 }
        let cursorColumn = 8 + (videoCursor % Self.videoRowSize) * 13 * 8
        steps.append(.character(UInt8(12 + (Int(realTime * 4) & 1)), x: cursorColumn, y: cursorRow))
    }

    private func drawMetalVideo(into steps: inout [MenuDrawing], realTime: Double, variables: ConsoleVariables) {
        func number(_ name: String) -> Float { QuakeNumber.value(of: variables.value(named: name) ?? "0") }
        steps.append(.maskedPicture("gfx/qplaque.lmp", x: 16, y: 4))
        steps.append(.centredPicture("gfx/vidmodes.lmp", y: 4))
        let labels = [
            "            Fullscreen", "               Display", "            Resolution",
            "             HUD style", "             HUD scale", "           Bar opacity",
        ]
        for (line, label) in labels.enumerated() { Self.print(label, x: 16, y: 32 + 8 * line, into: &steps) }
        let width = Int(number("vid_width"))
        let height = Int(number("vid_height"))
        let styles = ["classic", "translucent", "modern"]
        let style = min(max(Int(number("scr_hudstyle")), 0), 2)
        let scale = Int(number("scr_hudscale"))
        let values = [
            number("vid_fullscreen") != 0 ? "on" : "off",
            number("vid_fill") != 0 ? "fill window" : "4:3",
            MetalResolutionChoice.name(Int(number("r_resolution")), width: width, height: height),
            styles[style],
            number("vid_fill") == 0 ? "4:3 only" : scale <= 0 ? "auto" : "\(scale)x",
        ]
        for (line, value) in values.enumerated() { Self.print(value, x: 220, y: 32 + 8 * line, into: &steps) }
        Self.drawSlider(x: 220, y: 32 + 8 * 5, range: number("scr_sbaralpha"), into: &steps)
        Self.print("Translucent HUD only", x: 16 + 7 * 8, y: 32 + 8 * 7, into: &steps)
        steps.append(.character(UInt8(12 + (Int(realTime * 4) & 1)), x: 200, y: 32 + videoCursor * 8))
    }
}

/// `vid_testingmode`: a mode shown for five seconds before the previous one returns.
struct VideoTest: Sendable, Equatable {
    var previousMode: Int
    var testedMode: Int
    /// Set on the first frame after `T`, from that frame's real time.
    var endTime: Double?
}
