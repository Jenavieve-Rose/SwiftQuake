// SPDX-License-Identifier: GPL-2.0-or-later
// Key routing, the console line and the menus, checked against keys.c (Key_Event, Key_Console) and menu.c.
import QuakeClient
import QuakeCommands
import QuakeHost
import Testing

@Suite("Console and menus")
struct HostScreenTests {
    private static func host() -> GameHost {
        var host = GameHost()
        host.interpreter.enqueue("bind ` toggleconsole\nbind w +forward\n")
        host.advance(by: 0.1)
        return host
    }

    private static func press(_ keys: [Key], on host: inout GameHost) -> String {
        for key in keys {
            host.enqueue(.key(KeyEvent(key: key, isPressed: true)))
            host.enqueue(.key(KeyEvent(key: key, isPressed: false)))
        }
        return host.advance(by: 0.1)?.consoleOutput ?? ""
    }

    private static func keys(_ text: String) -> [Key] {
        text.utf8.map { Key(number: $0) }
    }

    @Test("Escape opens the main menu and closes it again")
    func escapeTogglesMenu() {
        var host = Self.host()
        _ = Self.press([.escape], on: &host)
        #expect(host.keyDestination == .menu)
        #expect(host.takeScreenSounds() == ["misc/menu2.wav"])
        _ = Self.press([.escape], on: &host)
        #expect(host.keyDestination == .game)
    }

    @Test("The console runs a typed line and echoes it with the prompt")
    func consoleRunsLine() {
        var host = Self.host()
        _ = Self.press([Key(number: UInt8(ascii: "`"))], on: &host)
        #expect(host.keyDestination == .console)
        let output = Self.press(Self.keys("echo hello") + [.enter], on: &host)
        #expect(output.contains("]echo hello\n"))
        #expect(output.contains("hello\n"))
    }

    @Test("Bound keys type at the console instead of pressing their buttons")
    func consoleTakesBoundKeys() {
        var host = Self.host()
        _ = Self.press([Key(number: UInt8(ascii: "`"))], on: &host)
        host.enqueue(.key(KeyEvent(key: Key(number: UInt8(ascii: "w")), isPressed: true)))
        host.advance(by: 0.1)
        #expect(!host.buttons[.forward].isHeld)
        let input = host.screenInput(consoleIsDown: true, isConsoleForcedUp: false)
        #expect(input.consoleLine == Array("]w".utf8))
    }

    @Test("Tab completes a command name")
    func tabCompletes() {
        var host = Self.host()
        _ = Self.press([Key(number: UInt8(ascii: "`"))], on: &host)
        _ = Self.press(Self.keys("toggleco") + [.tab], on: &host)
        let input = host.screenInput(consoleIsDown: true, isConsoleForcedUp: false)
        #expect(input.consoleLine == Array("]toggleconsole ".utf8))
    }

    @Test("Up recalls the last line")
    func historyRecalls() {
        var host = Self.host()
        _ = Self.press([Key(number: UInt8(ascii: "`"))], on: &host)
        _ = Self.press(Self.keys("echo one") + [.enter, .upArrow], on: &host)
        let input = host.screenInput(consoleIsDown: true, isConsoleForcedUp: false)
        #expect(input.consoleLine == Array("]echo one".utf8))
    }

    @Test("Quit asks first from the game, and yes quits")
    func quitAsks() {
        var host = Self.host()
        host.interpreter.enqueue("quit\n")
        host.advance(by: 0.1)
        #expect(host.keyDestination == .menu)
        #expect(!host.isQuitRequested)
        _ = Self.press([Key(number: UInt8(ascii: "y"))], on: &host)
        host.advance(by: 0.1)
        #expect(host.isQuitRequested)
    }

    @Test("The main menu draws its plaque, title, items and cursor over a faded game")
    func mainMenuDraws() {
        var host = Self.host()
        _ = Self.press([.escape, .downArrow], on: &host)
        let menu = host.screenInput(consoleIsDown: false, isConsoleForcedUp: false).menu
        #expect(menu.first == .fadeScreen)
        #expect(menu.contains(.maskedPicture("gfx/mainmenu.lmp", x: 72, y: 32)))
        #expect(
            menu.contains {
                if case .maskedPicture(let name, 54, 52) = $0 { name.hasPrefix("gfx/menudot") } else { false }
            })
    }

    @Test("Mouse motion is dropped while a menu has the keys")
    func menuDropsMouse() {
        var host = Self.host()
        _ = Self.press([.escape], on: &host)
        host.enqueue(.pointerMotion(SIMD2(10, 4)))
        #expect(host.advance(by: 0.1)?.pointerMotion == .zero)
    }

    @Test("The keys menu binds the next key pressed")
    func keysMenuBinds() {
        var host = Self.host()
        host.interpreter.enqueue("menu_keys\n")
        host.advance(by: 0.1)
        _ = Self.press([.enter, Key(number: UInt8(ascii: "k"))], on: &host)
        host.advance(by: 0.1)
        #expect(host.interpreter.bindings[Key(number: UInt8(ascii: "k"))] == "+attack")
    }

    @Test("The console key opens the console over the main menu, a Mac addition")
    func consoleOverMenu() {
        var host = Self.host()
        host.openMainMenu()
        _ = Self.press([Key(number: UInt8(ascii: "`"))], on: &host)
        #expect(host.keyDestination == .console)
        // With no game to go back to, closing the console brings the menu back (Con_ToggleConsole_f).
        _ = Self.press([Key(number: UInt8(ascii: "`"))], on: &host)
        #expect(host.keyDestination == .menu)
    }

    @Test("The keys menu keeps the console key while it waits for one, and binds nothing (M_Keys_Key)")
    func keysMenuBindsConsoleKey() {
        var host = Self.host()
        host.interpreter.enqueue("menu_keys\n")
        host.advance(by: 0.1)
        _ = Self.press([.enter, Key(number: UInt8(ascii: "`"))], on: &host)
        host.advance(by: 0.1)
        #expect(host.keyDestination == .menu)
        #expect(host.interpreter.bindings[Key(number: UInt8(ascii: "`"))] == "toggleconsole")
    }

    @Test("A map typed at the console closes it, as Host_Map_f does")
    func mapClosesConsole() {
        var host = Self.host()
        host.interpreter.registerCommand("map")  // LocalGame's command, which a bare host does not have.
        host.openMainMenu()
        _ = Self.press([Key(number: UInt8(ascii: "`"))], on: &host)
        _ = Self.press(Self.keys("map e1m1") + [.enter], on: &host)
        host.advance(by: 0.1)
        #expect(host.keyDestination == .game)
    }

    @Test("map with no level name leaves the console up")
    func bareMapKeepsConsole() {
        var host = Self.host()
        host.interpreter.registerCommand("map")
        _ = Self.press([Key(number: UInt8(ascii: "`"))], on: &host)
        _ = Self.press(Self.keys("map") + [.enter], on: &host)
        host.advance(by: 0.1)
        #expect(host.keyDestination == .console)
    }
}
