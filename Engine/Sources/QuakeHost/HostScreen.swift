// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake keys.c (key_dest, Key_Event's escape and typing paths, Key_Message,
// Key_Message_f), console.c (Con_ToggleConsole_f), menu.c (M_ToggleMenu_f, the menu_* commands, M_Draw's
// enter sound) and host_cmd.c (Host_Quit_f).
import QuakeClient
import QuakeCommands

/// The part of the program that receives keys the bindings didn't take (`key_dest`).
///
/// ``HostScreen`` holds the current destination, and `GameHost` reads it to decide what each key event does:
/// whether a bound key runs its binding, whether a typed key goes to an editor, and whether the mouse turns
/// the view.
///
/// ```swift
/// var host = GameHost()
/// host.enqueue(.key(.press(.escape)))
/// host.advance(by: 0.1)
/// // host.keyDestination == .menu
/// ```
public enum KeyDestination: Sendable, Equatable {
    /// The game: keys run their bindings and the mouse turns the view (`key_game`).
    case game

    /// The console: keys type into its input line (`key_console`).
    case console

    /// The chat line: keys type a `say` or `say_team` message (`key_message`).
    case message

    /// A menu: keys move through it, apart from the function keys, which still run their bindings
    /// (`key_menu`).
    case menu
}

/// The host's screen state: where keys go, the console line, the chat line and the menus.
///
/// `GameHost` owns one. It routes the keys that `KeyboardState` leaves for typing (and escape) to the
/// console, the chat line or the menu, depending on ``destination``, and it runs the console commands that
/// change that destination (`toggleconsole`, `togglemenu`, `messagemode` and the `menu_*` commands). The
/// state follows WinQuake's `key_dest`, `Con_ToggleConsole_f` and `M_ToggleMenu_f`.
///
/// Each frame, ``screenInput(consoleIsDown:isConsoleForcedUp:time:variables:bindings:)`` turns the editors
/// and the menu into the ``ScreenInput`` that the renderer draws, and ``takeSounds()`` hands over the
/// sounds the menus asked for.
///
/// ```swift
/// var screen = HostScreen()
/// _ = screen.run(ConsoleCommand(name: "menu_main"), context: MenuContext())
/// // screen.destination == .menu
/// ```
struct HostScreen: Sendable {
    /// The console commands that ``run(_:context:)`` handles, which `GameHost` registers with its interpreter.
    static let commands = [
        "toggleconsole", "togglemenu", "messagemode", "messagemode2", "menu_main", "menu_singleplayer", "menu_load",
        "menu_save", "menu_multiplayer", "menu_options", "menu_keys", "help", "menu_quit", "quit",
    ]

    /// Where typed keys go now (`key_dest`).
    var destination: KeyDestination = .game

    /// The console's input line, its history and its scroll position.
    var console = ConsoleEditor()

    /// The chat line, typed while ``destination`` is ``KeyDestination/message``.
    var chat = ChatEditor()

    /// The menu pages, each page's cursor, and what a key does to them.
    var menu = MenuSystem()

    /// The names of the sounds the menus asked for since ``takeSounds()`` last ran (`S_LocalSound`).
    var sounds: [String] = []

    /// A Boolean value that indicates whether `Host_Quit_f` ran, meaning the player chose to leave.
    var isQuitRequested = false

    /// Runs a command that changes the screen, or returns `nil` for any other command.
    ///
    /// The commands are the ones in ``commands``. `map` with an argument isn't one of them, but it returns the
    /// keys to the game first, as `Host_Map_f` removes the console and menus before a level loads; the command
    /// still goes on to the game, so this method returns `nil` for it. `menu_save` does nothing unless the
    /// context says a game can be saved. At the console `quit` sets ``isQuitRequested``; anywhere else it opens
    /// the quit menu, which asks first.
    ///
    /// ```swift
    /// let output = screen.run(ConsoleCommand(name: "toggleconsole"), context: context)
    /// // output == "" and screen.destination == .console
    /// ```
    ///
    /// - Parameters:
    ///   - command: The command to run.
    ///   - context: What the menus need to know about the game: whether it is connected and can be saved.
    /// - Returns: An empty string when the command was a screen command, or `nil` when it wasn't.
    mutating func run(_ command: ConsoleCommand, context: MenuContext) -> String? {
        // Host_Map_f (host_cmd.c) removes the console or menu before the level loads; the command itself still
        // goes on to the game.
        if command.name.lowercased() == "map", !command.arguments.isEmpty {
            destination = .game
            return nil
        }
        switch command.name.lowercased() {
        case "toggleconsole": toggleConsole(context: context)
        case "togglemenu": toggleMenu(context: context)
        case "messagemode", "messagemode2":
            destination = .message
            chat.isTeamMessage = command.name.lowercased() == "messagemode2"
        case "menu_main": openMenu(.main, context: context)
        case "menu_singleplayer": openMenu(.singlePlayer, context: context)
        case "menu_load": openMenu(.load, context: context)
        case "menu_save": if context.canSave { openMenu(.save, context: context) }
        case "menu_multiplayer": openMenu(.multiplayer, context: context)
        case "menu_options": openMenu(.options, context: context)
        case "menu_keys": openMenu(.keys, context: context)
        case "help": openMenu(.help, context: context)
        case "menu_quit": openQuit(context: context)
        case "quit":
            // From the game or a menu, quitting asks first; at the console it is immediate.
            if destination == .console { isQuitRequested = true } else { openQuit(context: context) }
        default: return nil
        }
        return ""
    }

    /// Handles escape, which can never be bound: it leaves the chat line or works the menu.
    ///
    /// In the chat line it abandons the message and returns to the game. In a menu it is a key for the menu,
    /// which may go back a page or close. From the game it opens the main menu (`M_ToggleMenu_f`). From the
    /// console it closes the console, which opens the main menu when there is no game to return to.
    ///
    /// - Parameters:
    ///   - context: What the menus need to know about the game.
    ///   - interpreter: The console that receives the commands and sounds the menu's effects ask for.
    mutating func pressEscape(context: MenuContext, interpreter: inout CommandInterpreter) {
        switch destination {
        case .message:
            _ = chat.type(.escape)
            destination = .game
        case .menu:
            apply(
                menu.press(.escape, context: context, interpreter: &interpreter), context: context,
                interpreter: &interpreter)
        case .game, .console: toggleMenu(context: context)
        }
    }

    /// Types a key that the bindings didn't take into whatever has the keyboard.
    ///
    /// The destination decides where it goes: the chat line, the menu, or the console's input line. A line
    /// the chat or console finishes is queued on `interpreter`. Over a menu the backquote and tilde open the
    /// console instead, unless the keys menu is waiting for a key to bind.
    ///
    /// - Parameters:
    ///   - key: The key, already shifted as typed.
    ///   - context: What the menus need to know about the game.
    ///   - interpreter: The console that runs entered lines and the commands the menu's effects ask for.
    /// - Returns: The console text the key prints, which is empty unless the console ran a line.
    mutating func type(_ key: Key, context: MenuContext, interpreter: inout CommandInterpreter) -> String {
        switch destination {
        case .message:
            let (command, isFinished) = chat.type(key)
            if let command { interpreter.enqueue(command) }
            if isFinished { destination = .game }
        case .menu:
            // WinQuake's menus swallow the console key, so the console needs escape first. The Mac version opens it
            // over any menu, but leaves the key to the keys menu while it waits for one to bind.
            if !menu.isGrabbingKey, key.number == UInt8(ascii: "`") || key.number == UInt8(ascii: "~") {
                destination = .console
                return ""
            }
            apply(
                menu.press(key, context: context, interpreter: &interpreter), context: context,
                interpreter: &interpreter)
        case .game, .console:
            return console.type(key, interpreter: &interpreter)
        }
        return ""
    }

    /// Checks the video menu's timed test against the clock.
    ///
    /// - Parameter realTime: The host's real time, in seconds.
    /// - Returns: The commands to queue now that the test ended, or none while it is still running.
    mutating func updateTimers(realTime: Double) -> [String] {
        menu.updateVideoTest(realTime: realTime)
    }

    /// Takes the sounds the menus asked for, including `M_Draw`'s enter sound, once for each opening.
    ///
    /// - Returns: The names of the sounds to play, such as `misc/menu2.wav`. ``sounds`` is empty afterwards.
    mutating func takeSounds() -> [String] {
        if destination == .menu, menu.playsEnterSound {
            sounds.append("misc/menu2.wav")
            menu.playsEnterSound = false
        }
        defer { sounds = [] }
        return sounds
    }

    /// Builds the host's part of the 2D layer for this frame.
    ///
    /// The console line is included while the console has the keyboard or is forced up. The chat line is
    /// prefixed with `say: ` or `say_team: `. The menu's drawing is included while a menu is open.
    ///
    /// - Parameters:
    ///   - consoleIsDown: A Boolean value that indicates whether the console is drawn over the screen.
    ///   - isConsoleForcedUp: A Boolean value that indicates whether no level is shown, so the console fills
    ///     the screen and takes typing (`con_forcedup`).
    ///   - time: The host's real time in seconds, which blinks the cursors.
    ///   - variables: The console variables the menu shows.
    ///   - bindings: The key bindings the keys menu shows.
    /// - Returns: The ``ScreenInput`` for the frame.
    func screenInput(
        consoleIsDown: Bool, isConsoleForcedUp: Bool, time: Double, variables: ConsoleVariables, bindings: KeyBindings
    ) -> ScreenInput {
        var input = ScreenInput()
        input.realTime = time
        if destination == .console || isConsoleForcedUp {
            input.consoleLine = console.currentLine
            input.consoleCursor = console.position
        }
        input.consoleBackscroll = console.backscroll
        if destination == .message {
            input.chatLine = Array((chat.isTeamMessage ? "say_team: " : "say: ").utf8) + chat.text
        }
        if destination == .menu {
            input.menu = menu.drawing(
                consoleIsDown: consoleIsDown, hostTime: time, realTime: time, variables: variables, bindings: bindings)
        }
        return input
    }

    /// Opens the console, or closes it (`Con_ToggleConsole_f`).
    ///
    /// Closing the console with no game to return to opens the main menu instead.
    ///
    /// - Parameter context: What the menus need to know about the game.
    private mutating func toggleConsole(context: MenuContext) {
        if destination == .console {
            if context.isConnected {
                destination = .game
                console.clearLine()
            } else {
                openMenu(.main, context: context)
            }
        } else {
            destination = .console
        }
    }

    /// Opens the main menu, or closes the menu (`M_ToggleMenu_f`).
    ///
    /// From another menu page it goes back to the main menu. From the console it toggles the console.
    ///
    /// - Parameter context: What the menus need to know about the game.
    private mutating func toggleMenu(context: MenuContext) {
        menu.playsEnterSound = true
        switch destination {
        case .menu:
            if menu.page != .main { openMenu(.main, context: context) } else { destination = .game }
        case .console: toggleConsole(context: context)
        case .game, .message: openMenu(.main, context: context)
        }
    }

    /// Gives the keys to the menu and opens `page`.
    ///
    /// - Parameters:
    ///   - page: The menu page to open.
    ///   - context: What the menus need to know about the game.
    private mutating func openMenu(_ page: MenuSystem.Page, context: MenuContext) {
        destination = .menu
        menu.open(page, context: context)
    }

    /// Opens the quit menu, which asks the player to confirm (`M_Menu_Quit_f`).
    ///
    /// - Parameter context: What the menus need to know about the game.
    private mutating func openQuit(context: MenuContext) {
        menu.openQuit(fromMenu: destination == .menu, context: context)
        destination = .menu
    }

    /// Carries out what a menu key asked for.
    ///
    /// The effects queue commands on the console, add sounds, and close the menu or toggle the console.
    /// When the menu queued `quit`, the keys go to the console so that the command isn't asked again.
    ///
    /// - Parameters:
    ///   - effects: What the menu did in response to a key.
    ///   - context: What the menus need to know about the game.
    ///   - interpreter: The console that receives the queued commands.
    private mutating func apply(
        _ effects: MenuSystem.Effects, context: MenuContext, interpreter: inout CommandInterpreter
    ) {
        for command in effects.firstCommands.reversed() { interpreter.enqueueFirst(command) }
        for command in effects.commands { interpreter.enqueue(command) }
        sounds += effects.sounds
        if effects.closesMenu { destination = .game }
        if effects.togglesConsole { toggleConsole(context: context) }
        // Saying yes to quit runs `quit` from the console, so it is not asked again.
        if effects.commands.contains("quit\n") { destination = .console }
    }
}
