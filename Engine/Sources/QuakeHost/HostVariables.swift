// SPDX-License-Identifier: GPL-2.0-or-later
// Declares the host's console variables for the registry (2.0 Phase 12): the screen, video modes, the Metal
// display and sound. Defaults follow WinQuake's screen.c, view.c, console.c, common.c and vid_win.c.
import QuakeClient
import QuakeCommands
import QuakeServer

/// The console variables the host, the renderers and the sound read.
public enum HostVariables {
    public static let registered = ConsoleVariable(
        "registered", defaultValue: "1", kind: .toggle, help: "1 when the registered game's files are present")
    public static let viewSize = ConsoleVariable(
        "viewsize", defaultValue: "100", flags: .archive,
        help: "100 shows the status bar, 110 the bar alone, 120 neither")
    public static let gamma = ConsoleVariable(
        "gamma", defaultValue: "1", flags: .archive, help: "Brightness; lower is brighter")
    public static let consoleSpeed = ConsoleVariable(
        "scr_conspeed", defaultValue: "300", help: "How fast the console slides, in rows a second")
    public static let notifyTime = ConsoleVariable(
        "con_notifytime", defaultValue: "3", help: "Seconds a console line stays at the top of the view")
    public static let crosshair = ConsoleVariable(
        "crosshair", defaultValue: "1", kind: .toggle, flags: .archive, help: "1 draws a crosshair")
    public static let crosshairX = ConsoleVariable(
        "cl_crossx", defaultValue: "0", help: "Crosshair offset to the right, in pixels")
    public static let crosshairY = ConsoleVariable(
        "cl_crossy", defaultValue: "0", help: "Crosshair offset downward, in pixels")
    /// vid_win.c: the mode in use (-1 until one is chosen) and the one to start in.
    public static let videoMode = ConsoleVariable(
        "vid_mode", defaultValue: "-1", help: "The software video mode in use")
    public static let defaultVideoMode = ConsoleVariable(
        "_vid_default_mode_win", defaultValue: "\(VideoMode.defaultMode)", flags: .archive,
        help: "The software video mode to start in")
    public static let integerScale = ConsoleVariable(
        "vid_integerscale", defaultValue: "0", kind: .toggle, flags: .archive,
        help: "1 scales the software picture by whole numbers only")
    public static let fullScreen = ConsoleVariable(
        "vid_fullscreen", defaultValue: "0", kind: .toggle, help: "1 fills the screen")
    public static let fill = ConsoleVariable(
        "vid_fill", defaultValue: "0", kind: .toggle, flags: .archive,
        help: "Metal: 1 fills the window instead of keeping 4:3")
    public static let resolution = ConsoleVariable(
        "r_resolution", defaultValue: "0", flags: .archive,
        help: "Metal: rows rendered; 0 native, -1 the 2D layer's own")
    public static let hudStyle = ConsoleVariable(
        "scr_hudstyle", defaultValue: "0", flags: .archive, help: "Metal: 0 classic, 1 translucent, 2 modern HUD")
    public static let hudScale = ConsoleVariable(
        "scr_hudscale", defaultValue: "0", flags: .archive, help: "Metal: HUD scale; 0 picks one for the window")
    public static let statusBarAlpha = ConsoleVariable(
        "scr_sbaralpha", defaultValue: "0.75", flags: .archive, help: "Metal: opacity of the translucent status bar")
    public static let softwareHUDScale = ConsoleVariable(
        "sw_hudscale", defaultValue: "1", flags: .archive,
        help: "Software: pixels per 2D pixel; 1 is WinQuake's, 0 the largest whole number")
    /// A Mac addition from later engines.
    public static let showFPS = ConsoleVariable(
        "scr_showfps", defaultValue: "0", kind: .toggle, flags: .archive,
        help: "1 shows the frame rate in the screen's top right corner")
    /// Drawing between host frames (`MotionSmoother`).
    public static let smoothMotion = ConsoleVariable(
        "cl_smoothmotion", defaultValue: "1", kind: .toggle, flags: .archive,
        help: "1 draws between game frames on screens faster than 72 Hz; 0 is WinQuake's pace")
    public static let spatialSound = ConsoleVariable(
        "snd_spatial", defaultValue: "0", kind: .toggle, flags: .archive,
        help: "1 places sounds around the listener; 0 is WinQuake's stereo panning")
    /// The window's drawable in pixels, kept current by the app for the video menu.
    public static let width = ConsoleVariable("vid_width", defaultValue: "0", help: "The window's width in pixels")
    public static let height = ConsoleVariable("vid_height", defaultValue: "0", help: "The window's height in pixels")

    /// Every variable the game registers after the engine's own, in WinQuake's registration order where it has
    /// one. The order is kept: tab completion and `config.cfg` follow it.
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
