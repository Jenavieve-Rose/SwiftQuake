// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake cl_input.c (kbutton_t, CL_KeyState) and client.h (the cl_ cvars).

/// A button the client reads when it builds a move.
///
/// Each case is one of WinQuake's `kbutton_t` values in `cl_input.c`. The host binds keys to them through
/// console commands such as `+forward`, and the client reads them through ``MoveControls`` once a frame.
/// The one button WinQuake registers that the client never reads, `+use`, has no case here.
///
/// ```swift
/// if controls.isHeld(.speed) { move *= settings.moveSpeedKey }
/// ```
public enum MoveButton: Sendable, CaseIterable {
    /// Moving straight up, as when swimming (`in_up`), at ``MoveSettings/upSpeed``.
    case moveUp

    /// Moving straight down, as when swimming (`in_down`), at ``MoveSettings/upSpeed``.
    case moveDown

    /// Turning left (`in_left`), or stepping left while ``strafe`` is held.
    case turnLeft

    /// Turning right (`in_right`), or stepping right while ``strafe`` is held.
    case turnRight

    /// Moving forward (`in_forward`), or looking up while ``keyboardLook`` is held.
    case forward

    /// Moving back (`in_back`), or looking down while ``keyboardLook`` is held.
    case back

    /// Looking up with the keyboard (`in_lookup`).
    case lookUp

    /// Looking down with the keyboard (`in_lookdown`).
    case lookDown

    /// The modifier that makes the turn keys and the mouse step sideways instead of turning (`in_strafe`).
    case strafe

    /// Stepping left (`in_moveleft`).
    case moveLeft

    /// Stepping right (`in_moveright`).
    case moveRight

    /// Running (`in_speed`): movement is multiplied by ``MoveSettings/moveSpeedKey`` and keyboard turning
    /// by ``MoveSettings/angleSpeedKey``.
    case speed

    /// Firing the weapon (`in_attack`), sent as bit 0 of the move's button byte.
    case attack

    /// Jumping (`in_jump`), sent as bit 1 of the move's button byte.
    case jump

    /// The modifier that makes ``forward`` and ``back`` look up and down instead of moving (`in_klook`).
    case keyboardLook

    /// The modifier that makes moving the mouse up and down look instead of moving forward and back
    /// (`in_mlook`).
    case mouseLook
}

/// A type that holds the state of the player's buttons and lets the client read it.
///
/// The host keeps the buttons: its key bindings press and release them. The client reads each one once a
/// frame while it builds a move (see ``GameClient/makeMove(controls:settings:impulse:frameTime:mouse:)``).
/// Two of the reads clear what happened to the button since the last read, so the order of reads matters,
/// and a second read in the same frame can give a different answer.
///
/// ```swift
/// var move = SIMD3<Float>.zero
/// move.x += settings.forwardSpeed * controls.keyState(.forward)
/// if controls.takePress(.attack) { buttons |= 1 }
/// ```
public protocol MoveControls {
    /// Returns `true` if `button` is down now; otherwise, `false`.
    ///
    /// This is `state & 1` in WinQuake. It reads the button without clearing anything.
    ///
    /// - Parameter button: The button to read.
    /// - Returns: `true` if the button is held.
    func isHeld(_ button: MoveButton) -> Bool

    /// Returns the share of the frame `button` was down, and forgets what happened to it since the last
    /// read.
    ///
    /// This is `CL_KeyState`. A press or release since the last read counts as part of the frame, and the
    /// share it gets is a fixed fraction, because WinQuake doesn't time the edges.
    ///
    /// - Parameter button: The button to read.
    /// - Returns: The share of the frame the button counts as down, from 0 to 1.
    mutating func keyState(_ button: MoveButton) -> Float

    /// Returns `true` if `button` is down or went down since the last read, and forgets the press;
    /// otherwise, `false`.
    ///
    /// This is `state & 3` in WinQuake's `CL_SendMove`, which reads attack and jump this way so that a tap
    /// shorter than a frame still fires or jumps once.
    ///
    /// - Parameter button: The button to read.
    /// - Returns: `true` if the button is held or was pressed since the last read.
    mutating func takePress(_ button: MoveButton) -> Bool
}

/// The client's movement settings, read from console variables each frame.
///
/// The host builds one with `MoveSettings(_:)` from the console's `cl_`, `v_` and `m_` variables, which fall
/// back to the defaults below for a variable that isn't set. The client reads it when it builds a move
/// (see ``GameClient/makeMove(controls:settings:impulse:frameTime:mouse:)``), turns the view with the mouse
/// and drifts the pitch back to level. Speeds are in world units a second and turn rates in degrees a
/// second, as the console variables are in WinQuake; the defaults are WinQuake's.
///
/// ```swift
/// var settings = MoveSettings()
/// settings.sensitivity = 5
/// client.makeMove(controls: &controls, settings: settings, impulse: 0, frameTime: 0.014)
/// ```
public struct MoveSettings: Sendable, Equatable {
    /// The speed of moving forward at full press, from `cl_forwardspeed`.
    ///
    /// The client also treats a forward move at this speed or faster as running forward when it decides
    /// whether to start drifting the pitch back to level.
    public var forwardSpeed: Float = 200

    /// The speed of moving back at full press, from `cl_backspeed`.
    public var backSpeed: Float = 200

    /// The speed of stepping sideways at full press, from `cl_sidespeed`.
    public var sideSpeed: Float = 350

    /// The speed of moving up or down at full press, from `cl_upspeed`.
    public var upSpeed: Float = 200

    /// What the move is multiplied by while ``MoveButton/speed`` is held, from `cl_movespeedkey`.
    public var moveSpeedKey: Float = 2

    /// How fast the turn keys turn the view, in degrees a second, from `cl_yawspeed`.
    public var yawSpeed: Float = 140

    /// How fast the look keys tilt the view, in degrees a second, from `cl_pitchspeed`.
    public var pitchSpeed: Float = 150

    /// What turning and looking are multiplied by while ``MoveButton/speed`` is held, from
    /// `cl_anglespeedkey`.
    public var angleSpeedKey: Float = 1.5

    /// How long the player must run forward, in seconds, before the view drifts back to level, from
    /// `v_centermove`.
    ///
    /// The wait applies after the view has been tilted with the mouse or the look keys.
    public var centerMove: Float = 0.15

    /// How fast the view drifts back to level, in degrees a second, from `v_centerspeed`.
    ///
    /// The drift starts at this speed and speeds up by this much every second.
    public var centerSpeed: Float = 500

    /// A multiplier on all mouse movement, from `sensitivity`.
    public var sensitivity: Float = 3

    /// The degrees the view turns for each unit of sideways mouse movement, from `m_yaw`.
    public var mouseYaw: Float = 0.022

    /// The degrees the view tilts for each unit of vertical mouse movement, from `m_pitch`.
    public var mousePitch: Float = 0.022

    /// The forward move for each unit of vertical mouse movement when the mouse isn't looking, from
    /// `m_forward`.
    public var mouseForward: Float = 1

    /// The sideways move for each unit of sideways mouse movement while strafing, from `m_side`.
    public var mouseSide: Float = 0.8

    /// A Boolean value that indicates whether mouse look turns sideways mouse movement into stepping
    /// instead of turning, from `lookstrafe`.
    public var looksStrafe = false

    /// Creates the settings with WinQuake's default values.
    public init() {}
}

/// What the client says about its player while signing on.
///
/// The host sets ``GameClient/identity`` when it connects. During sign-on the client forwards the name and
/// colour to the server as `name` and `color` commands, then sends `spawn` followed by the spawn parameters.
///
/// ```swift
/// client.identity = PlayerIdentity(name: "Ranger", color: 4 << 4 | 11)
/// ```
public struct PlayerIdentity: Sendable, Equatable {
    /// The player's name, from `_cl_name`.
    public var name = "player"

    /// The player's shirt and trouser colours, from `_cl_color`: the shirt in the high four bits and the
    /// trousers in the low four.
    public var color = 0

    /// The extra words of the `map` command, each followed by a space, which the client sends after `spawn`.
    public var spawnParameters = ""

    /// Creates an identity.
    ///
    /// - Parameters:
    ///   - name: The player's name.
    ///   - color: The shirt colour in the high four bits and the trouser colour in the low four.
    ///   - spawnParameters: The extra words of the `map` command, each followed by a space.
    public init(name: String = "player", color: Int = 0, spawnParameters: String = "") {
        self.name = name
        self.color = color
        self.spawnParameters = spawnParameters
    }
}
