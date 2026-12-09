// SPDX-License-Identifier: GPL-2.0-or-later
// Stands in for the joystick code of id Software's WinQuake in_win.c (IN_Commands: buttons as K_JOY1 to K_JOY4 and
// K_AUX5 on, the POV hat as K_AUX29 to K_AUX32). Every control becomes a key the player binds; none is bound by
// default (design doc D-2).
import GameController
import QuakeCommands
import QuakeHost

/// Reads the first extended gamepad once a frame and reports each control that went down or up as a key.
@MainActor
final class ControllerInput {
    /// A control and the key it acts as.
    private struct Control {
        let key: Key
        let isPressed: (GCExtendedGamepad) -> Bool
    }

    private static func aux(_ index: Int) -> Key { Key(number: UInt8(206 + index)) }
    private static let threshold: Float = 0.5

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

    private var held = Set<UInt8>()

    /// The key events since the last poll. A controller that goes away releases everything it held.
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

    /// Focus is gone: forget what was held, as the host releases every key itself.
    func reset() {
        held.removeAll()
    }
}
