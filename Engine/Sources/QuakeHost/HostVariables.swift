// SPDX-License-Identifier: GPL-2.0-or-later
// Declares the host's console variables for the registry (2.0 Phase 12): the screen, video modes, the Metal
// display and sound. Defaults follow WinQuake's screen.c, view.c, console.c, common.c and vid_win.c.
import QuakeClient
import QuakeCommands
import QuakeServer

/// The console variables the host, the renderers and the sound read.
///
/// Each property is a `ConsoleVariable` definition, not a value: ``registrationOrder`` lists them with the
/// client's and server's, and the host registers that list once at start-up. The ones marked Metal are read
/// only by the Metal renderer, and the software renderer keeps WinQuake's retail display. Defaults follow
/// WinQuake's `screen.c`, `view.c`, `console.c`, `common.c` and `vid_win.c`.
///
/// ```swift
/// let all = HostVariables.registrationOrder  // Registered in this order.
/// ```
public enum HostVariables {
    /// A toggle that is 1 when the registered game's files are present (`registered`).
    public static let registered = ConsoleVariable(
        "registered", defaultValue: "1", kind: .toggle, help: "1 when the registered game's files are present")

    /// The size of the 3D view (`viewsize`): 100 shows the status bar, 110 the bar alone, 120 neither.
    ///
    /// Saved to the configuration.
    public static let viewSize = ConsoleVariable(
        "viewsize", defaultValue: "100", flags: .archive,
        help: "100 shows the status bar, 110 the bar alone, 120 neither")

    /// The screen brightness (`gamma`); a lower value is brighter.
    ///
    /// Saved to the configuration.
    public static let gamma = ConsoleVariable(
        "gamma", defaultValue: "1", flags: .archive, help: "Brightness; lower is brighter")

    /// How fast the console slides, in rows a second (`scr_conspeed`).
    public static let consoleSpeed = ConsoleVariable(
        "scr_conspeed", defaultValue: "300", help: "How fast the console slides, in rows a second")

    /// How long a console line stays at the top of the view, in seconds (`con_notifytime`).
    public static let notifyTime = ConsoleVariable(
        "con_notifytime", defaultValue: "3", help: "Seconds a console line stays at the top of the view")

    /// A toggle that draws a crosshair at the centre of the view (`crosshair`).
    ///
    /// Saved to the configuration.
    public static let crosshair = ConsoleVariable(
        "crosshair", defaultValue: "1", kind: .toggle, flags: .archive, help: "1 draws a crosshair")

    /// The crosshair's offset to the right, in pixels (`cl_crossx`).
    public static let crosshairX = ConsoleVariable(
        "cl_crossx", defaultValue: "0", help: "Crosshair offset to the right, in pixels")

    /// The crosshair's offset downward, in pixels (`cl_crossy`).
    public static let crosshairY = ConsoleVariable(
        "cl_crossy", defaultValue: "0", help: "Crosshair offset downward, in pixels")

    /// The software video mode in use (`vid_mode`), -1 until one is chosen, as in `vid_win.c`.
    public static let videoMode = ConsoleVariable(
        "vid_mode", defaultValue: "-1", help: "The software video mode in use")

    /// The software video mode to start in (`_vid_default_mode_win`).
    ///
    /// Saved to the configuration. Its default is `VideoMode.defaultMode`.
    public static let defaultVideoMode = ConsoleVariable(
        "_vid_default_mode_win", defaultValue: "\(VideoMode.defaultMode)", flags: .archive,
        help: "The software video mode to start in")

    /// A toggle that scales the software picture by whole numbers only (`vid_integerscale`).
    ///
    /// Saved to the configuration.
    public static let integerScale = ConsoleVariable(
        "vid_integerscale", defaultValue: "0", kind: .toggle, flags: .archive,
        help: "1 scales the software picture by whole numbers only")

    /// A toggle that fills the screen (`vid_fullscreen`).
    public static let fullScreen = ConsoleVariable(
        "vid_fullscreen", defaultValue: "0", kind: .toggle, help: "1 fills the screen")

    /// A toggle that makes the Metal picture fill the window instead of keeping a 4:3 shape (`vid_fill`).
    ///
    /// Saved to the configuration.
    public static let fill = ConsoleVariable(
        "vid_fill", defaultValue: "0", kind: .toggle, flags: .archive,
        help: "Metal: 1 fills the window instead of keeping 4:3")

    /// The number of rows the Metal renderer draws (`r_resolution`).
    ///
    /// 0 is the window's native size and -1 is the 2D layer's own.
    ///
    /// Saved to the configuration.
    public static let resolution = ConsoleVariable(
        "r_resolution", defaultValue: "0", flags: .archive,
        help: "Metal: rows rendered; 0 native, -1 the 2D layer's own")

    /// The Metal HUD style (`scr_hudstyle`): 0 is the classic bar, 1 a translucent bar and 2 the modern HUD.
    ///
    /// Saved to the configuration.
    public static let hudStyle = ConsoleVariable(
        "scr_hudstyle", defaultValue: "0", flags: .archive, help: "Metal: 0 classic, 1 translucent, 2 modern HUD")

    /// The Metal HUD scale (`scr_hudscale`); 0 picks one for the window.
    ///
    /// Saved to the configuration.
    public static let hudScale = ConsoleVariable(
        "scr_hudscale", defaultValue: "0", flags: .archive, help: "Metal: HUD scale; 0 picks one for the window")

    /// The opacity of the Metal translucent status bar (`scr_sbaralpha`).
    ///
    /// Saved to the configuration.
    public static let statusBarAlpha = ConsoleVariable(
        "scr_sbaralpha", defaultValue: "0.75", flags: .archive, help: "Metal: opacity of the translucent status bar")

    /// The software renderer's pixels for each 2D pixel (`sw_hudscale`).
    ///
    /// 1 is WinQuake's and 0 is the largest whole number that fits.
    ///
    /// Saved to the configuration.
    public static let softwareHUDScale = ConsoleVariable(
        "sw_hudscale", defaultValue: "1", flags: .archive,
        help: "Software: pixels per 2D pixel; 1 is WinQuake's, 0 the largest whole number")

    /// A toggle that shows the frame rate in the screen's top right corner (`scr_showfps`).
    ///
    /// A Mac addition from later engines. Saved to the configuration.
    public static let showFPS = ConsoleVariable(
        "scr_showfps", defaultValue: "0", kind: .toggle, flags: .archive,
        help: "1 shows the frame rate in the screen's top right corner")

    /// A toggle that draws between host frames on screens faster than 72 Hz (`cl_smoothmotion`).
    ///
    /// Drawing between host frames is done by `MotionSmoother`; 0 is WinQuake's pace. Saved to the
    /// configuration.
    public static let smoothMotion = ConsoleVariable(
        "cl_smoothmotion", defaultValue: "1", kind: .toggle, flags: .archive,
        help: "1 draws between game frames on screens faster than 72 Hz; 0 is WinQuake's pace")

    /// A toggle that places sounds around the listener (`snd_spatial`); 0 is WinQuake's stereo panning.
    ///
    /// Saved to the configuration.
    public static let spatialSound = ConsoleVariable(
        "snd_spatial", defaultValue: "0", kind: .toggle, flags: .archive,
        help: "1 places sounds around the listener; 0 is WinQuake's stereo panning")

    /// The window's drawable width in pixels (`vid_width`), kept current by the app for the video menu.
    public static let width = ConsoleVariable("vid_width", defaultValue: "0", help: "The window's width in pixels")

    /// The window's drawable height in pixels (`vid_height`), kept current by the app for the video menu.
    public static let height = ConsoleVariable("vid_height", defaultValue: "0", help: "The window's height in pixels")

    /// Every variable the game registers after the engine's own, in WinQuake's registration order where it has
    /// one.
    ///
    /// The order is kept: tab completion and `config.cfg` follow it. It joins the server's variables, the
    /// client's (see `ClientVariables`) and this enum's.
    public static let registrationOrder: [ConsoleVariable] =
        ServerVariable.allCases.map(\.consoleVariable) + [
            ClientVariables.name, ClientVariables.color, ClientVariables.upSpeed, ClientVariables.forwardSpeed,
            ClientVariables.backSpeed, ClientVariables.sideSpeed, ClientVariables.moveSpeedKey,
            ClientVariables.yawSpeed, ClientVariables.pitchSpeed, ClientVariables.angleSpeedKey,
            ClientVariables.centerMove, ClientVariables.centerSpeed,
        ] + ServerVariable.gameRules + [
            registered, viewSize, gamma, ClientVariables.mousePitch, ClientVariables.mouseYaw,
            ClientVariables.mouseForward, ClientVariables.mouseSide, ClientVariables.lookSpring,
            ClientVariables.lookStrafe, consoleSpeed, notifyTime, crosshair, crosshairX, crosshairY,
            ClientVariables.wheelWeapons, ServerVariable.hostName, videoMode, defaultVideoMode, integerScale,
            fullScreen, fill, resolution, hudStyle, hudScale, statusBarAlpha, softwareHUDScale, showFPS,
            smoothMotion, spatialSound, width, height,
        ]
}
