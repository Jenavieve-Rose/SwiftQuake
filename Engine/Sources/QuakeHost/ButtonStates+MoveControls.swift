// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake cl_input.c (CL_KeyState, CL_SendMove's button bits).
import QuakeClient

extension ButtonStates: MoveControls {
    public func isHeld(_ button: MoveButton) -> Bool {
        self[ButtonAction(button)].isHeld
    }

    /// `CL_KeyState`: a press or release since the last read counts as part of the frame.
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

    /// `state & 3` for attack and jump; the press is cleared once read.
    public mutating func takePress(_ button: MoveButton) -> Bool {
        let action = ButtonAction(button)
        let phases = self[action].phases
        self[action].phases.remove(.pressedSinceRead)
        return !phases.isDisjoint(with: [.held, .pressedSinceRead])
    }
}

extension ButtonAction {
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
