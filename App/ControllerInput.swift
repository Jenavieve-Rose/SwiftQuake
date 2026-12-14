// SPDX-License-Identifier: GPL-2.0-or-later
// Stands in for the joystick code of id Software's WinQuake in_win.c (IN_Commands: buttons as K_JOY1 to K_JOY4 and
// K_AUX5 on, the POV hat as K_AUX29 to K_AUX32). Every control becomes a key the player binds; none is bound by
// default (design doc D-2).
import GameController
import QuakeCommands
import QuakeHost

/// Reads the first extended gamepad once a frame and reports each control that went down or up as a key.
///
/// Each button, trigger, thumbstick direction and D-pad direction is a ``Control`` that acts as one key
/// number: the four face buttons are keys 203 to 206 (`K_JOY1` to `K_JOY4`), and the rest are the auxiliary
/// keys from 207 up (`K_AUX1` and on). None is bound to a command by default, so the player binds them.
/// ``poll()`` compares each control's state with the set remembered in `held` and reports only the
/// changes; ``reset()`` clears that memory when focus is lost.
///
/// ``GameController`` owns one and queues what ``poll()`` returns each frame:
///
/// ```swift
/// for event in gamepad.poll() { session.enqueue(.key(event)) }
/// ```
@MainActor
final class ControllerInput {
    /// A control and the key it acts as.
    ///
    /// ``controls`` lists one for each button, trigger and thumbstick or D-pad direction. ``poll()`` asks
    /// each whether it is held and compares the answer with the key's entry in `held`.
    ///
    /// ```swift
    /// Control(key: Key(number: 203)) { $0.buttonA.isPressed }
    /// ```
    private struct Control {
        /// The key the control acts as.
        let key: Key

        /// Returns `true` when the control is held on the given gamepad.
        ///
        /// A thumbstick direction counts as held once the axis passes ``threshold``.
        let isPressed: (GCExtendedGamepad) -> Bool
    }

    /// Returns the key for auxiliary key number `index`, which is key number 206 + `index`.
    ///
    /// - Parameter index: The auxiliary key's number, where 1 is the first (`K_AUX1`, key number 207).
    /// - Returns: The key with that number.
    private static func aux(_ index: Int) -> Key { Key(number: UInt8(206 + index)) }

    /// How far a thumbstick axis must be pushed, from 0 to 1, before its direction counts as pressed.
    private static let threshold: Float = 0.5

    /// Every control, with the key it acts as.
    ///
    /// The face buttons are keys 203 to 206, shoulders, triggers, menu, options and stick clicks are
    /// auxiliary keys 1 to 8, the left stick's four directions are 9 to 12, the right stick's 13 to 16, and
    /// the D-pad's are 29 to 32.
    private static let controls: [Control] = [
        Control(key: Key(number: 203)) { $0.buttonA.isPressed },
        Control(key: Key(number: 204)) { $0.buttonB.isPressed },
        Control(key: Key(number: 205)) { $0.buttonX.isPressed },
        Control(key: Key(number: 206)) { $0.buttonY.isPressed },
        Control(key: aux(1)) { $0.leftShoulder.isPressed },
        Control(key: aux(2)) { $0.rightShoulder.isPressed },
        Control(key: aux(3)) { $0.leftTrigger.isPressed },
        Control(key: aux(4)) { $0.rightTrigger.isPressed },
        Control(key: aux(5)) { $0.buttonMenu.isPressed },
        Control(key: aux(6)) { $0.buttonOptions?.isPressed == true },
        Control(key: aux(7)) { $0.leftThumbstickButton?.isPressed == true },
        Control(key: aux(8)) { $0.rightThumbstickButton?.isPressed == true },
        Control(key: aux(9)) { $0.leftThumbstick.yAxis.value > threshold },
        Control(key: aux(10)) { $0.leftThumbstick.xAxis.value > threshold },
        Control(key: aux(11)) { $0.leftThumbstick.yAxis.value < -threshold },
        Control(key: aux(12)) { $0.leftThumbstick.xAxis.value < -threshold },
        Control(key: aux(13)) { $0.rightThumbstick.yAxis.value > threshold },
        Control(key: aux(14)) { $0.rightThumbstick.xAxis.value > threshold },
        Control(key: aux(15)) { $0.rightThumbstick.yAxis.value < -threshold },
        Control(key: aux(16)) { $0.rightThumbstick.xAxis.value < -threshold },
        Control(key: aux(29)) { $0.dpad.up.isPressed },
        Control(key: aux(30)) { $0.dpad.right.isPressed },
        Control(key: aux(31)) { $0.dpad.down.isPressed },
        Control(key: aux(32)) { $0.dpad.left.isPressed },
    ]

    /// The numbers of the keys reported as down and not yet reported as up.
    private var held = Set<UInt8>()

    /// Returns the key events since the last poll.
    ///
    /// A controller that goes away releases everything it held.
    ///
    /// The gamepad is the current controller if there is one, otherwise the first connected controller that
    /// has an extended gamepad. With none, every control reads as released.
    ///
    /// - Returns: One event for each control whose state changed since the last call, in the order of
    ///   ``controls``; empty when nothing changed.
    func poll() -> [KeyEvent] {
        let pad =
            GCController.current?.extendedGamepad ?? GCController.controllers().lazy.compactMap(\.extendedGamepad).first
        var events: [KeyEvent] = []
        for control in Self.controls {
            let isDown = pad.map(control.isPressed) ?? false
            guard isDown != held.contains(control.key.number) else { continue }
            if isDown { held.insert(control.key.number) } else { held.remove(control.key.number) }
            events.append(KeyEvent(key: control.key, isPressed: isDown))
        }
        return events
    }

    /// Forgets which keys the controller holds.
    ///
    /// The app calls it when the window loses focus, because the host releases every key itself.
    func reset() {
        held.removeAll()
    }
}
