// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake menu.c: the main, single player, load, save, multiplayer, options, keys,
// help and quit menus (M_Menu_*_f, M_*_Key). The network menus wait for Phase 9; until then the
// multiplayer menu says "No Communications Available", as WinQuake does without a network driver.
import QuakeCommands

/// What the menus need to know of the game.
public struct MenuContext: Sendable {
    /// `cls.state == ca_connected`.
    public var isConnected = false
    /// `sv.active`.
    public var isServerActive = false
    /// A single-player level is running and not at intermission, so it can be saved.
    public var canSave = false
    /// Where the load and save menus look for `s0` to `s11` (M_ScanSaves).
    public var saves: SaveDirectory?
    /// `con_forcedup`: no level is shown, so the console fills the screen and takes typing.
    public var isConsoleForcedUp = false
    /// Which video menu Options opens: the software renderer's modes or the Metal renderer's settings.
    public var videoMenu = VideoMenuKind.software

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
struct MenuSystem: Sendable {
    enum Page: Sendable, Equatable {
        case main, singlePlayer, load, save, multiplayer, options, keys, help, quit, video
        /// "Are you sure you want to start a new game?", WinQuake's `SCR_ModalMessage`.
        case confirmNewGame
    }

    static let saveSlotCount = 12
    static let helpPageCount = 6
    static let unusedSlot = "--- UNUSED SLOT ---"

    var page: Page = .main
    var mainCursor = 0
    var singlePlayerCursor = 0
    var multiplayerCursor = 0
    var loadCursor = 0
    var optionsCursor = 0
    var keysCursor = 0
    var helpPage = 0
    /// `vid_line`, or the Metal page's line.
    var videoCursor = 0
    var videoTest: VideoTest?
    var videoMenuKind = VideoMenuKind.software
    /// Waiting for the key to bind to the keys menu's line.
    var isGrabbingKey = false
    var slotTitles: [String?] = []
    /// Where escape from the quit question goes: back to that menu, or to the game.
    var pageBeforeQuit: Page?
    var quitMessage = 0
    /// `m_entersound`: play `menu2.wav` when the menu is next drawn.
    var playsEnterSound = false

    /// What a key press asks of the host.
    struct Effects: Sendable {
        var commands: [String] = []
        /// Text to run before anything else pending (`Cbuf_InsertText`).
        var firstCommands: [String] = []
        var sounds: [String] = []
        var closesMenu = false
        var togglesConsole = false
    }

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

    /// M_Keydown.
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

    /// M_Menu_Quit_f: remembers the menu it came from, if any.
    mutating func openQuit(fromMenu: Bool, context: MenuContext) {
        guard page != .quit || !fromMenu else { return }
        pageBeforeQuit = fromMenu ? page : nil
        quitMessage = (quitMessage + 1) & 7
        open(.quit, context: context)
    }

    // MARK: Pages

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

    private mutating func pressMultiplayer(_ key: Key, context: MenuContext, effects: inout Effects) {
        switch key {
        case .escape: open(.main, context: context)
        case .downArrow, .upArrow:
            Self.move(&multiplayerCursor, by: key == .downArrow ? 1 : -1, count: 3, effects: &effects)
        default: break  // No network driver until Phase 9, so enter does nothing, as in WinQuake.
        }
    }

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

    // M_ScanSaves.
    private mutating func scanSaves(_ context: MenuContext) {
        slotTitles =
            context.saves?.slotTitles(count: Self.saveSlotCount) ?? Array(repeating: nil, count: Self.saveSlotCount)
    }

    /// Moves a cursor round its items with `menu1.wav`.
    static func move(_ cursor: inout Int, by step: Int, count: Int, effects: inout Effects) {
        effects.sounds.append("misc/menu1.wav")
        cursor = (cursor + step + count) % count
    }
}
