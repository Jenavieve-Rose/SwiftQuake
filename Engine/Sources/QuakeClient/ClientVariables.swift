// SPDX-License-Identifier: GPL-2.0-or-later
// Declares the client's console variables for the registry (2.0 Phase 12). Defaults and flags follow WinQuake's
// cl_main.c, cl_input.c, view.c and in_win.c.
import QuakeCommands

/// The console variables the client reads: the player's name and colours, movement and turning speeds, and the
/// mouse.
///
/// Each property is a `ConsoleVariable` definition that the host lists in `HostVariables.registrationOrder`
/// and registers once at start-up; the client reads the current value through the registry, as WinQuake's
/// `cl_main.c`, `cl_input.c` and `view.c` read their `cvar_t` values. Defaults and flags match WinQuake's.
///
/// ```swift
/// let definitions = [ClientVariables.forwardSpeed, ClientVariables.sideSpeed]
/// ```
public enum ClientVariables {
    /// The player's name, sent to the server (`_cl_name`).
    ///
    /// Saved to the configuration.
    public static let name = ConsoleVariable(
        "_cl_name", defaultValue: "player", kind: .text, flags: .archive, help: "Your name")

    /// The player's shirt and trouser colours (`_cl_color`), as shirt times 16 plus trousers.
    ///
    /// Saved to the configuration.
    public static let color = ConsoleVariable(
        "_cl_color", defaultValue: "0", flags: .archive, help: "Your shirt and pants colours, shirt times 16 plus pants"
    )

    /// The speed of swimming up and down, in units a second (`cl_upspeed`).
    public static let upSpeed = ConsoleVariable("cl_upspeed", defaultValue: "200", help: "Swimming up and down speed")

    /// The speed of moving forward, in units a second (`cl_forwardspeed`).
    ///
    /// Saved to the configuration. The help text notes that 400 always runs.
    public static let forwardSpeed = ConsoleVariable(
        "cl_forwardspeed", defaultValue: "200", flags: .archive, help: "Forward speed; 400 always runs")

    /// The speed of moving backward, in units a second (`cl_backspeed`).
    ///
    /// Saved to the configuration. The help text notes that 400 always runs.
    public static let backSpeed = ConsoleVariable(
        "cl_backspeed", defaultValue: "200", flags: .archive, help: "Backward speed; 400 always runs")

    /// The speed of strafing, in units a second (`cl_sidespeed`).
    public static let sideSpeed = ConsoleVariable("cl_sidespeed", defaultValue: "350", help: "Strafing speed")

    /// How much holding `+speed` multiplies movement (`cl_movespeedkey`).
    public static let moveSpeedKey = ConsoleVariable(
        "cl_movespeedkey", defaultValue: "2.0", help: "How much +speed multiplies movement")

    /// The keyboard turning speed, in degrees a second (`cl_yawspeed`).
    public static let yawSpeed = ConsoleVariable(
        "cl_yawspeed", defaultValue: "140", help: "Keyboard turning speed in degrees a second")

    /// The keyboard looking speed, in degrees a second (`cl_pitchspeed`).
    public static let pitchSpeed = ConsoleVariable(
        "cl_pitchspeed", defaultValue: "150", help: "Keyboard looking speed in degrees a second")

    /// How much holding `+speed` multiplies keyboard turning and looking (`cl_anglespeedkey`).
    public static let angleSpeedKey = ConsoleVariable(
        "cl_anglespeedkey", defaultValue: "1.5", help: "How much +speed multiplies turning")

    /// The distance the player must move before the view recentres with `lookspring` (`v_centermove`).
    public static let centerMove = ConsoleVariable(
        "v_centermove", defaultValue: "0.15", help: "Distance moved before the view recentres with lookspring")

    /// How fast the view recentres (`v_centerspeed`).
    public static let centerSpeed = ConsoleVariable(
        "v_centerspeed", defaultValue: "500", help: "How fast the view recentres")

    /// The mouse looking scale, in degrees for each count of mouse movement (`m_pitch`).
    ///
    /// Saved to the configuration. A negative value inverts looking.
    public static let mousePitch = ConsoleVariable(
        "m_pitch", defaultValue: "0.022", flags: .archive, help: "Mouse looking scale; negative inverts")

    /// The mouse turning scale, in degrees for each count of mouse movement (`m_yaw`).
    ///
    /// Saved to the configuration.
    public static let mouseYaw = ConsoleVariable(
        "m_yaw", defaultValue: "0.022", flags: .archive, help: "Mouse turning scale")

    /// The scale of mouse movement used to move forward and back (`m_forward`).
    ///
    /// Saved to the configuration.
    public static let mouseForward = ConsoleVariable(
        "m_forward", defaultValue: "1", flags: .archive, help: "Mouse forward movement scale")

    /// The scale of mouse movement used to strafe (`m_side`).
    ///
    /// Saved to the configuration.
    public static let mouseSide = ConsoleVariable(
        "m_side", defaultValue: "0.8", flags: .archive, help: "Mouse strafing scale")

    /// A toggle that recentres the view when mouse look is released (`lookspring`).
    ///
    /// Saved to the configuration.
    public static let lookSpring = ConsoleVariable(
        "lookspring", defaultValue: "0", kind: .toggle, flags: .archive,
        help: "1 recentres the view when mouse look is released")

    /// A toggle that makes the mouse strafe while mouse look is held (`lookstrafe`).
    ///
    /// Saved to the configuration.
    public static let lookStrafe = ConsoleVariable(
        "lookstrafe", defaultValue: "0", kind: .toggle, flags: .archive,
        help: "1 makes the mouse strafe while mouse look is held")

    /// An unbound mouse wheel picks weapons: down the next (impulse 10), up the previous (impulse 12).
    public static let wheelWeapons = ConsoleVariable(
        "cl_wheelweapons", defaultValue: "1", kind: .toggle, flags: .archive,
        help: "1 lets an unbound mouse wheel change weapons")
}
