// SPDX-License-Identifier: GPL-2.0-or-later
// What the host draws over the game, after id Software's WinQuake console.c (Con_DrawInput, Con_DrawNotify's
// chat line, con_backscroll) and menu.c (M_Draw and the drawing helpers it calls).

/// One drawing step of a menu, in 320 by 200 screen coordinates.
///
/// The host's menu system turns the open menu into a list of these every frame, and the renderers draw
/// them in order over the game. Each case names the WinQuake `menu.c` or `draw.c` function it stands for.
/// Picture names are paths in the game files, such as `gfx/ttl_main.lmp`, and `x` and `y` are in screen
/// pixels from the top left.
///
/// ```swift
/// let steps: [MenuDrawing] = [.fadeScreen, .centredPicture("gfx/ttl_main.lmp", y: 4)]
/// ```
public enum MenuDrawing: Sendable, Equatable {
    /// `Draw_FadeScreen`: every pixel but one in four set to black, over the game.
    case fadeScreen
    /// `Draw_ConsoleBackground (vid.height)`: the menu over a console that is down.
    case consoleBackground
    /// `M_DrawPic`: a picture from the game files, every pixel drawn.
    case picture(String, x: Int, y: Int)
    /// `M_DrawPic ((320 - width) / 2, y)`: a title centred across the screen.
    case centredPicture(String, y: Int)
    /// `M_DrawTransPic`: a picture whose colour 255 is see-through.
    case maskedPicture(String, x: Int, y: Int)
    /// `M_DrawCharacter`: one character of `conchars`; 128 and up are the brown set.
    case character(UInt8, x: Int, y: Int)
}

/// The host's part of the 2D layer: the console's input line and scroll, the chat line and the menu.
///
/// The game client doesn't know about any of these, because they depend on the keyboard. The host builds a
/// value each frame and stores it in ``HUDState/screen``, and the renderers draw it over the game and the
/// status bar. An empty value, from ``init()``, draws nothing extra.
///
/// ```swift
/// var input = ScreenInput()
/// input.chatLine = Array("say: hello".utf8)
/// hud.screen = input
/// ```
public struct ScreenInput: Sendable, Equatable {
    /// The line being typed at the console, starting with `]`, while the console has the keyboard or is
    /// forced down; `nil` otherwise.
    public var consoleLine: [UInt8]?
    /// Where the console's cursor is in `consoleLine` (`key_linepos`).
    public var consoleCursor = 1
    /// `con_backscroll`: lines the console is scrolled back.
    public var consoleBackscroll = 0
    /// The chat line, `say: ` and the text so far, while a message is typed.
    public var chatLine: [UInt8]?
    /// The menu's drawing, empty when no menu is open.
    public var menu: [MenuDrawing] = []
    /// `realtime`, which blinks the cursors.
    public var realTime: Double = 0

    /// The Mac's frame counter (`scr_showfps`): frames per second, or nil when it is off.
    public var framesPerSecond: Int?

    /// Creates an input with no console line, no chat line, no menu and no frame counter.
    public init() {}
}
