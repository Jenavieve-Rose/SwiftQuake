// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake cl_input.c (kbutton_t, CL_KeyState) and client.h (the cl_ cvars).

/// The buttons the client reads when it builds a move.
public enum MoveButton: Sendable, CaseIterable {
    case moveUp, moveDown, turnLeft, turnRight, forward, back, lookUp, lookDown
    case strafe, moveLeft, moveRight, speed, attack, jump, keyboardLook, mouseLook
}

/// Where the client reads its buttons. The host keeps them; reading one clears what happened
/// to it since the last read, so the order of reads matters.
public protocol MoveControls {
    /// Whether the button is down now (`state & 1`).
    func isHeld(_ button: MoveButton) -> Bool
    /// `CL_KeyState`: the share of the frame the button was down, from 0 to 1, with the
    /// fractions WinQuake gives presses and releases that happened since the last read.
    mutating func keyState(_ button: MoveButton) -> Float
    /// Whether the button was down or pressed since the last read (`state & 3`); clears the press.
    mutating func takePress(_ button: MoveButton) -> Bool
}

/// The client's movement settings, read from console variables each frame.
public struct MoveSettings: Sendable, Equatable {
    public var forwardSpeed: Float = 200
    public var backSpeed: Float = 200
    public var sideSpeed: Float = 350
    public var upSpeed: Float = 200
    public var moveSpeedKey: Float = 2
    public var yawSpeed: Float = 140
    public var pitchSpeed: Float = 150
    public var angleSpeedKey: Float = 1.5
    /// `v_centermove` and `v_centerspeed`: when and how fast the view recenters while running.
    public var centerMove: Float = 0.15
    public var centerSpeed: Float = 500
    /// `sensitivity`, `m_yaw`, `m_pitch`, `m_forward`, `m_side` and `lookstrafe`: how the mouse turns and moves.
    public var sensitivity: Float = 3
    public var mouseYaw: Float = 0.022
    public var mousePitch: Float = 0.022
    public var mouseForward: Float = 1
    public var mouseSide: Float = 0.8
    public var looksStrafe = false

    public init() {}
}

/// What the client says about its player while signing on (`cl_name`, `cl_color` and the
/// extra words of the `map` command).
public struct PlayerIdentity: Sendable, Equatable {
    public var name = "player"
    public var color = 0
    public var spawnParameters = ""

    public init(name: String = "player", color: Int = 0, spawnParameters: String = "") {
        self.name = name
        self.color = color
        self.spawnParameters = spawnParameters
    }
}
