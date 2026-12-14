// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake cl_input.c (CL_KeyState, CL_SendMove's button bits).
import QuakeClient

extension ButtonStates: MoveControls {
    /// Returns `true` if `button` is down now; otherwise, `false`.
    ///
    /// This is `state & 1` in WinQuake. It reads the button without clearing anything.
    ///
    /// ```swift
    /// let isMouseLooking = session.host.buttons.isHeld(.mouseLook)
    /// ```
    ///
    /// - Parameter button: The button to read.
    /// - Returns: `true` if at least one key holds the button.
    public func isHeld(_ button: MoveButton) -> Bool {
        self[ButtonAction(button)].isHeld
    }

    /// Returns the share of the frame `button` was down, and forgets what happened to it since the last
    /// read.
    ///
    /// This is `CL_KeyState`: a press or release since the last read counts as part of the frame. WinQuake
    /// doesn't time the edges, so it gives each combination a fixed share:
    ///
    /// - Down all frame, or up all frame: 1 or 0.
    /// - Pressed since the last read and still down: 0.5.
    /// - Released since the last read: 0.
    /// - Both pressed and released: 0.75 if the button is down now, or 0.25 if it is up.
    ///
    /// The client multiplies the result by a speed such as `cl_forwardspeed`. Because the read clears
    /// ``ButtonState/Phases/pressedSinceRead`` and ``ButtonState/Phases/releasedSinceRead``, a second read
    /// in the same frame gives 1 or 0.
    ///
    /// - Parameter button: The button to read.
    /// - Returns: The share of the frame the button counts as down, from 0 to 1.
    public mutating func keyState(_ button: MoveButton) -> Float {
        let action = ButtonAction(button)
        let phases = self[action].phases
        let pressed = phases.contains(.pressedSinceRead)
        let released = phases.contains(.releasedSinceRead)
        let held = phases.contains(.held)
        self[action].phases = phases.intersection(.held)
        switch (pressed, released) {
        case (true, false): return held ? 0.5 : 0  // Pressed and held this frame.
        case (false, true): return 0  // Released this frame.
        case (false, false): return held ? 1 : 0
        case (true, true): return held ? 0.75 : 0.25  // Released and re-pressed, or pressed and released.
        }
    }

    /// Returns `true` if `button` is down or went down since the last read, and forgets the press;
    /// otherwise, `false`.
    ///
    /// This is `state & 3` in WinQuake's `CL_SendMove`, which reads attack and jump this way so that a tap
    /// shorter than a frame still fires or jumps once. Only ``ButtonState/Phases/pressedSinceRead`` is
    /// cleared; a release since the last read is kept.
    ///
    /// - Parameter button: The button to read.
    /// - Returns: `true` if the button is held or was pressed since the last read.
    public mutating func takePress(_ button: MoveButton) -> Bool {
        let action = ButtonAction(button)
        let phases = self[action].phases
        self[action].phases.remove(.pressedSinceRead)
        return !phases.isDisjoint(with: [.held, .pressedSinceRead])
    }
}

extension ButtonAction {
    /// Creates the action that holds the state of the client's `button`.
    ///
    /// Every `MoveButton` has an action of the same name. ``ButtonAction/use`` is the one action with no
    /// `MoveButton`, because the client never reads it.
    ///
    /// - Parameter button: The button the client asks for.
    init(_ button: MoveButton) {
        self =
            switch button {
            case .moveUp: .moveUp
            case .moveDown: .moveDown
            case .turnLeft: .turnLeft
            case .turnRight: .turnRight
            case .forward: .forward
            case .back: .back
            case .lookUp: .lookUp
            case .lookDown: .lookDown
            case .strafe: .strafe
            case .moveLeft: .moveLeft
            case .moveRight: .moveRight
            case .speed: .speed
            case .attack: .attack
            case .jump: .jump
            case .keyboardLook: .keyboardLook
            case .mouseLook: .mouseLook
            }
    }
}
