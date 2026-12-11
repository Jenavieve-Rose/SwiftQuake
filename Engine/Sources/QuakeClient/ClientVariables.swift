// SPDX-License-Identifier: GPL-2.0-or-later
// Declares the client's console variables for the registry (2.0 Phase 12). Defaults and flags follow WinQuake's
// cl_main.c, cl_input.c, view.c and in_win.c.
import QuakeCommands

/// The console variables the client reads: the player's name and colours, movement and turning speeds, and the
/// mouse.
public enum ClientVariables {
    public static let name = ConsoleVariable(
        "_cl_name", defaultValue: "player", kind: .text, flags: .archive, help: "Your name")
    public static let color = ConsoleVariable(
        "_cl_color", defaultValue: "0", flags: .archive, help: "Your shirt and pants colours, shirt times 16 plus pants"
    )
    public static let upSpeed = ConsoleVariable("cl_upspeed", defaultValue: "200", help: "Swimming up and down speed")
    public static let forwardSpeed = ConsoleVariable(
        "cl_forwardspeed", defaultValue: "200", flags: .archive, help: "Forward speed; 400 always runs")
    public static let backSpeed = ConsoleVariable(
        "cl_backspeed", defaultValue: "200", flags: .archive, help: "Backward speed; 400 always runs")
    public static let sideSpeed = ConsoleVariable("cl_sidespeed", defaultValue: "350", help: "Strafing speed")
    public static let moveSpeedKey = ConsoleVariable(
        "cl_movespeedkey", defaultValue: "2.0", help: "How much +speed multiplies movement")
    public static let yawSpeed = ConsoleVariable(
        "cl_yawspeed", defaultValue: "140", help: "Keyboard turning speed in degrees a second")
    public static let pitchSpeed = ConsoleVariable(
        "cl_pitchspeed", defaultValue: "150", help: "Keyboard looking speed in degrees a second")
    public static let angleSpeedKey = ConsoleVariable(
        "cl_anglespeedkey", defaultValue: "1.5", help: "How much +speed multiplies turning")
    public static let centerMove = ConsoleVariable(
        "v_centermove", defaultValue: "0.15", help: "Distance moved before the view recentres with lookspring")
    public static let centerSpeed = ConsoleVariable(
        "v_centerspeed", defaultValue: "500", help: "How fast the view recentres")
    public static let mousePitch = ConsoleVariable(
        "m_pitch", defaultValue: "0.022", flags: .archive, help: "Mouse looking scale; negative inverts")
    public static let mouseYaw = ConsoleVariable(
        "m_yaw", defaultValue: "0.022", flags: .archive, help: "Mouse turning scale")
    public static let mouseForward = ConsoleVariable(
        "m_forward", defaultValue: "1", flags: .archive, help: "Mouse forward movement scale")
    public static let mouseSide = ConsoleVariable(
        "m_side", defaultValue: "0.8", flags: .archive, help: "Mouse strafing scale")
    public static let lookSpring = ConsoleVariable(
        "lookspring", defaultValue: "0", kind: .toggle, flags: .archive,
        help: "1 recentres the view when mouse look is released")
    public static let lookStrafe = ConsoleVariable(
        "lookstrafe", defaultValue: "0", kind: .toggle, flags: .archive,
        help: "1 makes the mouse strafe while mouse look is held")
    /// An unbound mouse wheel picks weapons: down the next (impulse 10), up the previous (impulse 12).
    public static let wheelWeapons = ConsoleVariable(
        "cl_wheelweapons", defaultValue: "1", kind: .toggle, flags: .archive,
        help: "1 lets an unbound mouse wheel change weapons")
}
