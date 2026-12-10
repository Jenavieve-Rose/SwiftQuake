// SPDX-License-Identifier: GPL-2.0-or-later
// The video menus, checked against WinQuake's vid_win.c (VID_MenuKey's cursor arithmetic, Enter, T and D, and
// the five-second test in VID_Update) and menu.c (the Options menu's Video Options line).
import QuakeClient
import QuakeCommands
import QuakeFoundation
import Testing

@testable import QuakeHost

@Suite("Video menus")
struct VideoMenuTests {
    private static let variables: [(String, String, Bool)] = [
        ("vid_mode", "-1", false), ("_vid_default_mode_win", "3", true), ("vid_fullscreen", "0", false),
        ("vid_fill", "0", true), ("r_resolution", "0", true), ("scr_hudstyle", "0", true),
        ("scr_hudscale", "0", true), ("scr_sbaralpha", "0.75", true), ("vid_width", "1920", false),
        ("vid_height", "1080", false), ("crosshair", "0", true), ("sw_hudscale", "1", true),
        ("cl_wheelweapons", "1", true), ("snd_spatial", "0", true),
    ]

    /// A host with the video variables, its menu open at Video Options.
    private static func host() -> GameHost {
        var host = GameHost()
        for (name, value, archived) in variables {
            host.interpreter.registerVariable(ConsoleVariable(name, defaultValue: value, isArchived: archived))
        }
        host.interpreter.enqueue("menu_options\n")
        host.advance(by: 0.1)
        _ = press([.upArrow, .enter], on: &host)
        return host
    }

    @discardableResult
    private static func press(_ keys: [Key], on host: inout GameHost) -> HostFrame? {
        for key in keys {
            host.enqueue(.key(KeyEvent(key: key, isPressed: true)))
            host.enqueue(.key(KeyEvent(key: key, isPressed: false)))
        }
        return host.advance(by: 0.1)
    }

    private static func value(_ name: String, _ host: GameHost) -> Float {
        QuakeNumber.value(of: host.interpreter.variables.value(named: name) ?? "nan")
    }

    @Test("Video Options is the last Options line and opens the mode list")
    func opensFromOptions() {
        let host = Self.host()
        #expect(host.keyDestination == .menu)
        let menu = host.screenInput(consoleIsDown: false, isConsoleForcedUp: false).menu
        #expect(menu.contains(.centredPicture("gfx/vidmodes.lmp", y: 4)))
        // The current mode, 320x200 fullscreen, is printed white; the others brown.
        let white = Array("320x200".utf8).enumerated().map { MenuDrawing.character($1, x: 16 + 8 * $0, y: 84) }
        #expect(white.allSatisfy(menu.contains))
    }

    @Test("Arrows move round WinQuake's grid of three and Enter sets the mode")
    func cursorArithmetic() {
        var host = Self.host()
        Self.press([.leftArrow, .enter], on: &host)
        #expect(Self.value("vid_mode", host) == 2)
        Self.press([.downArrow, .enter], on: &host)
        #expect(Self.value("vid_mode", host) == 5)
        Self.press([.upArrow, .upArrow, .enter], on: &host)
        #expect(Self.value("vid_mode", host) == 14)
        Self.press([.downArrow, .downArrow, .enter], on: &host)
        #expect(Self.value("vid_mode", host) == 5)
    }

    @Test("T shows a mode for five seconds, then the previous one returns; D makes the current one the default")
    func testAndDefault() {
        var host = Self.host()
        Self.press([.downArrow, .enter], on: &host)
        #expect(Self.value("vid_mode", host) == 3)
        Self.press([.rightArrow, Key(number: UInt8(ascii: "t"))], on: &host)
        #expect(Self.value("vid_mode", host) == 4)
        for _ in 0..<30 { host.advance(by: 0.1) }
        #expect(Self.value("vid_mode", host) == 4)
        for _ in 0..<30 { host.advance(by: 0.1) }
        #expect(Self.value("vid_mode", host) == 3)
        Self.press([.enter], on: &host)
        Self.press([Key(number: UInt8(ascii: "d"))], on: &host)
        #expect(Self.value("_vid_default_mode_win", host) == 4)
    }

    @Test("The display-matched 4:3 mode is a fifth fullscreen row, and Enter selects it")
    func nativeMode() {
        var host = Self.host()
        let menu = host.screenInput(consoleIsDown: false, isConsoleForcedUp: false).menu
        let name = Array("native 4:3".utf8).enumerated().map { MenuDrawing.character($1 | 128, x: 16 + 8 * $0, y: 116) }
        #expect(name.allSatisfy(menu.contains))
        Self.press([.upArrow, .enter], on: &host)
        #expect(Self.value("vid_mode", host) == 15)
        #expect(VideoMode.all[15].matchesDisplay && VideoMode.all[15].isFullScreen)
    }

    @Test("H steps the software HUD scale 1, 2 … 8, auto, and the menu names the setting")
    func hudScaleKey() {
        var host = Self.host()
        let line = Array("H for HUD scale: 1x (original)".utf8)
        let menu = host.screenInput(consoleIsDown: false, isConsoleForcedUp: false).menu
        #expect(
            line.enumerated().map { MenuDrawing.character($1 | 128, x: 40 + 8 * $0, y: 180) }.allSatisfy(menu.contains))
        var seen: [Float] = []
        for _ in 0..<9 {
            Self.press([Key(number: UInt8(ascii: "h"))], on: &host)
            seen.append(Self.value("sw_hudscale", host))
        }
        #expect(seen == [2, 3, 4, 5, 6, 7, 8, 0, 1])
    }

    @Test("The Metal page cycles fullscreen, fill, resolution, HUD style, HUD scale and bar opacity")
    func metalPage() {
        var host = GameHost()
        for (name, value, archived) in Self.variables {
            host.interpreter.registerVariable(ConsoleVariable(name, defaultValue: value, isArchived: archived))
        }
        host.screen.menu.videoMenuKind = .metal
        host.screen.destination = .menu
        host.screen.menu.page = .video
        Self.press([.enter], on: &host)
        #expect(Self.value("vid_fullscreen", host) == 1)
        Self.press([.downArrow, .enter], on: &host)
        #expect(Self.value("vid_fill", host) == 1)
        Self.press([.downArrow, .leftArrow], on: &host)
        #expect(Self.value("r_resolution", host) == 2160)
        Self.press([.downArrow, .rightArrow, .rightArrow], on: &host)
        #expect(Self.value("scr_hudstyle", host) == 2)
        Self.press([.downArrow, .rightArrow], on: &host)
        #expect(Self.value("scr_hudscale", host) == 1)
        Self.press([.downArrow, .leftArrow], on: &host)
        #expect(abs(Self.value("scr_sbaralpha", host) - 0.65) < 0.001)
        #expect(MetalResolutionChoice.name(1080, width: 2880, height: 1800) == "1728x1080")
        #expect(MetalResolutionChoice.name(0, width: 2880, height: 1800) == "2880x1800")
    }

    @Test("The Options line above Video Options turns spatial sound on and off")
    func spatialSoundLine() {
        var host = Self.host()
        Self.press([.escape, .upArrow, .enter], on: &host)
        #expect(Self.value("snd_spatial", host) == 1)
        var menu = host.screenInput(consoleIsDown: false, isConsoleForcedUp: false).menu
        let on = Array("on".utf8).enumerated().map { MenuDrawing.character($1 ^ 128, x: 220 + 8 * $0, y: 144) }
        #expect(on.allSatisfy(menu.contains))
        Self.press([.leftArrow], on: &host)
        #expect(Self.value("snd_spatial", host) == 0)
        menu = host.screenInput(consoleIsDown: false, isConsoleForcedUp: false).menu
        let label = Array("Spatial Sound".utf8).enumerated().map {
            MenuDrawing.character($1 ^ 128, x: 88 + 8 * $0, y: 144)
        }
        #expect(label.allSatisfy(menu.contains))
    }

    @Test("The Options line above Spatial Sound turns the crosshair on and off")
    func crosshairLine() {
        var host = Self.host()
        Self.press([.escape, .upArrow, .upArrow, .enter], on: &host)
        #expect(Self.value("crosshair", host) == 1)
        Self.press([.leftArrow], on: &host)
        #expect(Self.value("crosshair", host) == 0)
        let menu = host.screenInput(consoleIsDown: false, isConsoleForcedUp: false).menu
        let label = Array("Crosshair".utf8).enumerated().map {
            MenuDrawing.character($1 ^ 128, x: 120 + 8 * $0, y: 136)
        }
        #expect(label.allSatisfy(menu.contains))
    }

    @Test("The Options line above Crosshair turns the mouse wheel's weapon picking on and off")
    func wheelWeaponsLine() {
        var host = Self.host()
        Self.press([.escape, .upArrow, .upArrow, .upArrow, .enter], on: &host)
        #expect(Self.value("cl_wheelweapons", host) == 0)
        Self.press([.rightArrow], on: &host)
        #expect(Self.value("cl_wheelweapons", host) == 1)
        let menu = host.screenInput(consoleIsDown: false, isConsoleForcedUp: false).menu
        let label = Array("Mouse Wheel Weapons".utf8).enumerated().map {
            MenuDrawing.character($1 ^ 128, x: 40 + 8 * $0, y: 128)
        }
        #expect(label.allSatisfy(menu.contains))
    }
}
