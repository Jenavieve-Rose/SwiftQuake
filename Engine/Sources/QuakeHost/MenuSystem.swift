// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake menu.c: the main, single player, load, save, multiplayer, options, keys,
// help and quit menus (M_Menu_*_f, M_*_Key). The network menus wait for Phase 9; until then the
// multiplayer menu says "No Communications Available", as WinQuake does without a network driver.
import QuakeCommands

/// What the menus need to know of the game.
///
/// The host builds one each time it handles a key or draws a menu, because the menus decide what to offer
/// from it: whether Save is available, whether starting a new game needs a confirmation, which save slots
/// to list and which video page Options opens.
///
/// ```swift
/// let context = MenuContext(isConnected: true, isServerActive: true, canSave: true)
/// screen.openMenu(.save, context: context)
/// ```
public struct MenuContext: Sendable {
    /// A Boolean value that indicates whether the client is connected to a game (`cls.state == ca_connected`).
    public var isConnected = false

    /// A Boolean value that indicates whether a local server is running (`sv.active`).
    public var isServerActive = false

    /// A Boolean value that indicates whether a single-player level is running and not at intermission, so
    /// it can be saved.
    public var canSave = false

    /// Where the load and save menus look for `s0` to `s11` (`M_ScanSaves`), or `nil` when there is none.
    public var saves: SaveDirectory?

    /// A Boolean value that indicates whether no level is shown, so the console fills the screen and takes
    /// typing (`con_forcedup`).
    public var isConsoleForcedUp = false

    /// Which video menu Options opens: the software renderer's modes or the Metal renderer's settings.
    public var videoMenu = VideoMenuKind.software

    /// Creates a context from the game's state.
    ///
    /// - Parameters:
    ///   - isConnected: Whether the client is connected to a game.
    ///   - isServerActive: Whether a local server is running.
    ///   - canSave: Whether the current level can be saved.
    ///   - saves: Where the save slots are, or `nil` for none.
    ///   - isConsoleForcedUp: Whether the console is forced to fill the screen.
    ///   - videoMenu: Which video menu Options opens.
    public init(
        isConnected: Bool = false, isServerActive: Bool = false, canSave: Bool = false, saves: SaveDirectory? = nil,
        isConsoleForcedUp: Bool = false, videoMenu: VideoMenuKind = .software
    ) {
        self.videoMenu = videoMenu
        self.isConnected = isConnected
        self.isConsoleForcedUp = isConsoleForcedUp
        self.isServerActive = isServerActive
        self.canSave = canSave
        self.saves = saves
    }
}

/// The menu state (`m_state` and each menu's cursor) and what a key does to it.
///
/// `HostScreen` owns one. It holds which ``Page`` is showing and a cursor for each page, and it turns a key
/// press into changes to that state plus an ``Effects`` value that asks the host to run commands, play
/// sounds, close the menu or toggle the console. It never touches the game directly: everything it needs
/// to know comes in as a ``MenuContext``, and the settings it changes go through the command interpreter.
/// ``drawing(consoleIsDown:hostTime:realTime:variables:bindings:)`` turns the state into the list of
/// pictures and characters the screen draws. The options, keys and video pages are in
/// `MenuSystem+Options.swift` and `MenuSystem+Video.swift`; drawing is in `MenuSystem+Drawing.swift`.
///
/// ```swift
/// var menu = MenuSystem()
/// menu.open(.main, context: MenuContext())
/// let effects = menu.press(.enter, context: MenuContext(), interpreter: &interpreter)
/// // menu.page == .singlePlayer
/// ```
struct MenuSystem: Sendable {
    /// A menu the player can be looking at (`m_state`).
    ///
    /// ``MenuSystem/page`` holds the one showing. Each page has its own key handler, and most have a cursor
    /// in ``MenuSystem``. ``quit`` and ``confirmNewGame`` are questions drawn over another page.
    enum Page: Sendable, Equatable {
        /// The main menu: Single Player, Multiplayer, Options, Help and Quit.
        case main

        /// The single-player menu: New Game, Load and Save.
        case singlePlayer

        /// The list of save slots to load from.
        case load

        /// The list of save slots to save to.
        case save

        /// The multiplayer menu, which says no network is available because the network menus aren't
        /// built yet.
        case multiplayer

        /// The options menu: controls, console, defaults and the settings sliders.
        case options

        /// The menu that binds a key to each action.
        case keys

        /// The help screens, one picture for each ``MenuSystem/helpPage``.
        case help

        /// The "Are you sure you want to quit?" question, drawn over the page it was opened from.
        case quit

        /// The video menu: the software renderer's mode list or the Metal renderer's settings, as
        /// ``MenuSystem/videoMenuKind`` says.
        case video

        /// "Are you sure you want to start a new game?", WinQuake's `SCR_ModalMessage`.
        case confirmNewGame
    }

    /// The number of save slots the load and save menus list, `s0` to `s11`.
    static let saveSlotCount = 12

    /// The number of help pictures, `gfx/help0.lmp` to `gfx/help5.lmp`.
    static let helpPageCount = 6

    /// The title the load and save menus show for a slot with no save.
    static let unusedSlot = "--- UNUSED SLOT ---"

    /// The page being shown or last shown (`m_state`).
    var page: Page = .main

    /// The highlighted line of the main menu, counting from 0.
    var mainCursor = 0

    /// The highlighted line of the single-player menu, counting from 0.
    var singlePlayerCursor = 0

    /// The highlighted line of the multiplayer menu, counting from 0.
    var multiplayerCursor = 0

    /// The highlighted save slot of the load and save menus, which share it, counting from 0.
    var loadCursor = 0

    /// The highlighted line of the options menu, counting from 0 (see ``optionsCount``).
    var optionsCursor = 0

    /// The highlighted action of the keys menu, an index into ``bindableActions``.
    var keysCursor = 0

    /// The help picture being shown, from 0 to ``helpPageCount`` minus 1.
    var helpPage = 0

    /// The highlighted mode of the software video menu (`vid_line`), or the highlighted line of the Metal
    /// page, counting from 0.
    var videoCursor = 0

    /// The mode test in progress on the software video page, or `nil` when none is.
    var videoTest: VideoTest?

    /// Which video page the video menu shows, taken from the context when the page opens.
    var videoMenuKind = VideoMenuKind.software

    /// A Boolean value that indicates whether the keys menu is waiting for the key to bind to the
    /// highlighted action.
    var isGrabbingKey = false

    /// The title of each save slot, or `nil` for a slot with no save, as of the last time a load or save page
    /// opened (`M_ScanSaves`).
    var slotTitles: [String?] = []

    /// Where escape from the quit question goes: back to that menu, or to the game when it is `nil`.
    var pageBeforeQuit: Page?

    /// Which of the eight quit messages the quit question shows, from 0 to 7.
    var quitMessage = 0

    /// A Boolean value that indicates whether `menu2.wav` should play when the menu is next drawn
    /// (`m_entersound`).
    var playsEnterSound = false

    /// What a key press asks of the host.
    ///
    /// ``press(_:context:interpreter:)`` returns one. The host runs ``commands`` through the command buffer,
    /// plays ``sounds`` and then closes the menu or toggles the console if asked.
    struct Effects: Sendable {
        /// Console commands to queue after what is already pending, each ending in a newline.
        var commands: [String] = []

        /// Text to run before anything else pending (`Cbuf_InsertText`).
        var firstCommands: [String] = []

        /// The names of the sounds to play, such as `misc/menu1.wav`.
        var sounds: [String] = []

        /// A Boolean value that indicates whether the key closed the menu and returned to the game.
        var closesMenu = false

        /// A Boolean value that indicates whether the key asked for the console to open.
        var togglesConsole = false
    }

    /// Shows a page and prepares it.
    ///
    /// The enter sound is set to play. Opening the load or save page rescans the save slots (`M_ScanSaves`),
    /// opening help starts at its first picture, and opening the video page resets its cursor if the video
    /// menu kind has changed since it was last open.
    ///
    /// - Parameters:
    ///   - page: The page to show.
    ///   - context: What the menus know of the game, which says where the saves are and which video menu to use.
    mutating func open(_ page: Page, context: MenuContext) {
        self.page = page
        playsEnterSound = true
        if page == .load || page == .save { scanSaves(context) }
        if page == .help { helpPage = 0 }
        if page == .video {
            if context.videoMenu != videoMenuKind { videoCursor = 0 }
            videoMenuKind = context.videoMenu
        }
    }

    /// Applies a key press to the page being shown (`M_Keydown`).
    ///
    /// ```swift
    /// let effects = menu.press(.escape, context: context, interpreter: &interpreter)
    /// if effects.closesMenu { screen.destination = .game }
    /// ```
    ///
    /// - Parameters:
    ///   - key: The key that was pressed.
    ///   - context: What the menus know of the game.
    ///   - interpreter: The command interpreter, whose variables and key bindings the options and keys pages
    ///     read and change.
    /// - Returns: What the host must do as a result: commands to run, sounds to play, and whether to close the
    ///   menu or toggle the console.
    mutating func press(_ key: Key, context: MenuContext, interpreter: inout CommandInterpreter) -> Effects {
        var effects = Effects()
        switch page {
        case .main: pressMain(key, context: context, effects: &effects)
        case .singlePlayer: pressSinglePlayer(key, context: context, effects: &effects)
        case .load, .save: pressSlots(key, context: context, effects: &effects)
        case .multiplayer: pressMultiplayer(key, context: context, effects: &effects)
        case .options: pressOptions(key, context: context, interpreter: &interpreter, effects: &effects)
        case .keys: pressKeys(key, context: context, interpreter: &interpreter, effects: &effects)
        case .help: pressHelp(key, context: context)
        case .video: pressVideo(key, context: context, interpreter: &interpreter, effects: &effects)
        case .quit: pressQuit(key, effects: &effects)
        case .confirmNewGame:
            if key.number == UInt8(ascii: "y") || key.number == UInt8(ascii: "Y") {
                effects.closesMenu = true
                effects.commands = ["disconnect\n", "maxplayers 1\n", "map start\n"]
            } else if key == .escape || key.number == UInt8(ascii: "n") || key.number == UInt8(ascii: "N") {
                open(.singlePlayer, context: context)
            }
        }
        return effects
    }

    /// Opens the quit question and remembers the menu it came from, if any (`M_Menu_Quit_f`).
    ///
    /// It does nothing when the quit question is already showing and `fromMenu` is `true`. Each call picks the
    /// next of the eight quit messages.
    ///
    /// - Parameters:
    ///   - fromMenu: Whether a menu is open, so that Escape returns to it; `false` when the question comes
    ///     from the game, and Escape returns to the game.
    ///   - context: What the menus know of the game.
    mutating func openQuit(fromMenu: Bool, context: MenuContext) {
        guard page != .quit || !fromMenu else { return }
        pageBeforeQuit = fromMenu ? page : nil
        quitMessage = (quitMessage + 1) & 7
        open(.quit, context: context)
    }

    // MARK: Pages

    /// Handles a key on the main menu: moves the cursor, or opens the page of the highlighted line.
    ///
    /// - Parameters:
    ///   - key: The key that was pressed.
    ///   - context: What the menus know of the game.
    ///   - effects: The effects to add the page's sounds and commands to.
    private mutating func pressMain(_ key: Key, context: MenuContext, effects: inout Effects) {
        switch key {
        case .escape: effects.closesMenu = true
        case .downArrow, .upArrow: Self.move(&mainCursor, by: key == .downArrow ? 1 : -1, count: 5, effects: &effects)
        case .enter:
            playsEnterSound = true
            switch mainCursor {
            case 0: open(.singlePlayer, context: context)
            case 1: open(.multiplayer, context: context)
            case 2: open(.options, context: context)
            case 3: open(.help, context: context)
            default: openQuit(fromMenu: true, context: context)
            }
        default: break
        }
    }

    /// Handles a key on the single-player menu: starts a new game, or opens the load or save page.
    ///
    /// Choosing New Game asks for confirmation while a server is running. Save is only available when the
    /// context says the level can be saved.
    ///
    /// - Parameters:
    ///   - key: The key that was pressed.
    ///   - context: What the menus know of the game.
    ///   - effects: The effects to add the page's sounds and commands to.
    private mutating func pressSinglePlayer(_ key: Key, context: MenuContext, effects: inout Effects) {
        switch key {
        case .escape: open(.main, context: context)
        case .downArrow, .upArrow:
            Self.move(&singlePlayerCursor, by: key == .downArrow ? 1 : -1, count: 3, effects: &effects)
        case .enter:
            playsEnterSound = true
            switch singlePlayerCursor {
            case 0:
                if context.isServerActive {
                    open(.confirmNewGame, context: context)
                } else {
                    effects.closesMenu = true
                    effects.commands = ["maxplayers 1\n", "map start\n"]
                }
            case 1: open(.load, context: context)
            default: if context.canSave { open(.save, context: context) }
            }
        default: break
        }
    }

    /// Handles a key on the load and save pages, which share one list of slots.
    ///
    /// Enter on a load page queues `load sN` for a slot that has a save, and on a save page `save sN`.
    ///
    /// - Parameters:
    ///   - key: The key that was pressed.
    ///   - context: What the menus know of the game.
    ///   - effects: The effects to add the page's sounds and commands to.
    private mutating func pressSlots(_ key: Key, context: MenuContext, effects: inout Effects) {
        switch key {
        case .escape: open(.singlePlayer, context: context)
        case .enter:
            if page == .load {
                effects.sounds.append("misc/menu2.wav")
                guard slotTitles.indices.contains(loadCursor), slotTitles[loadCursor] != nil else { return }
                effects.commands = ["load s\(loadCursor)\n"]
            } else {
                effects.commands = ["save s\(loadCursor)\n"]
            }
            effects.closesMenu = true
        case .upArrow, .leftArrow, .downArrow, .rightArrow:
            let step = key == .upArrow || key == .leftArrow ? -1 : 1
            Self.move(&loadCursor, by: step, count: Self.saveSlotCount, effects: &effects)
        default: break
        }
    }

    /// Handles a key on the multiplayer menu, where only the cursor and Escape do anything.
    ///
    /// - Parameters:
    ///   - key: The key that was pressed.
    ///   - context: What the menus know of the game.
    ///   - effects: The effects to add the page's sounds and commands to.
    private mutating func pressMultiplayer(_ key: Key, context: MenuContext, effects: inout Effects) {
        switch key {
        case .escape: open(.main, context: context)
        case .downArrow, .upArrow:
            Self.move(&multiplayerCursor, by: key == .downArrow ? 1 : -1, count: 3, effects: &effects)
        default: break  // No network driver until Phase 9, so enter does nothing, as in WinQuake.
        }
    }

    /// Handles a key on the help pages: the arrows turn the page, wrapping at both ends.
    ///
    /// - Parameters:
    ///   - key: The key that was pressed.
    ///   - context: What the menus know of the game.
    private mutating func pressHelp(_ key: Key, context: MenuContext) {
        switch key {
        case .escape: open(.main, context: context)
        case .upArrow, .rightArrow:
            playsEnterSound = true
            helpPage = (helpPage + 1) % Self.helpPageCount
        case .downArrow, .leftArrow:
            playsEnterSound = true
            helpPage = (helpPage + Self.helpPageCount - 1) % Self.helpPageCount
        default: break
        }
    }

    /// Handles a key on the quit question: Y quits, and Escape or N goes back.
    ///
    /// - Parameters:
    ///   - key: The key that was pressed.
    ///   - effects: The effects to add the page's sounds and commands to.
    private mutating func pressQuit(_ key: Key, effects: inout Effects) {
        switch key.number {
        case Key.escape.number, UInt8(ascii: "n"), UInt8(ascii: "N"):
            if let pageBeforeQuit {
                page = pageBeforeQuit
                playsEnterSound = true
            } else {
                effects.closesMenu = true
            }
        case UInt8(ascii: "y"), UInt8(ascii: "Y"):
            effects.commands = ["quit\n"]
        default: break
        }
    }

    /// Reads the title of each save slot into ``slotTitles`` (`M_ScanSaves`).
    ///
    /// - Parameter context: What the menus know of the game, which says where the saves are.
    private mutating func scanSaves(_ context: MenuContext) {
        slotTitles =
            context.saves?.slotTitles(count: Self.saveSlotCount) ?? Array(repeating: nil, count: Self.saveSlotCount)
    }

    /// Moves a cursor round its items with `menu1.wav`.
    ///
    /// - Parameters:
    ///   - cursor: The cursor to move, which wraps from the last item to the first and back.
    ///   - step: How far to move, usually 1 or -1.
    ///   - count: The number of items the cursor moves among.
    ///   - effects: The effects to add the sound to.
    static func move(_ cursor: inout Int, by step: Int, count: Int, effects: inout Effects) {
        effects.sounds.append("misc/menu1.wav")
        cursor = (cursor + step + count) % count
    }
}
