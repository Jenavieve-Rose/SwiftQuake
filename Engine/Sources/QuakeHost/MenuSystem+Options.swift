// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake menu.c (M_Options_Key, M_AdjustSliders, bindnames, M_FindKeysForCommand,
// M_UnbindCommand, M_Keys_Key).
import Foundation
import QuakeCommands
import QuakeFoundation

extension MenuSystem {
    /// The options menu's lines: customise controls, console, defaults, nine settings, wheel weapons, the
    /// crosshair, spatial sound, then the video menu.
    ///
    /// WinQuake's mouse line appears only in a Windows window; its crosshair and wheel weapons had no menu
    /// line, and spatial sound is SwiftQuake's own.
    static let optionsCount = 16

    /// `bindnames`: the actions the keys menu binds, and how it names them.
    static let bindableActions: [(command: String, name: String)] = [
        ("+attack", "attack"), ("impulse 10", "next weapon"), ("impulse 12", "prev weapon"),
        ("+jump", "jump / swim up"),
        ("+forward", "walk forward"), ("+back", "backpedal"), ("+left", "turn left"), ("+right", "turn right"),
        ("+speed", "run"), ("+moveleft", "step left"), ("+moveright", "step right"), ("+strafe", "sidestep"),
        ("+lookup", "look up"), ("+lookdown", "look down"), ("centerview", "center view"),
        ("+mlook", "mouse look"), ("+klook", "keyboard look"), ("+moveup", "swim up"), ("+movedown", "swim down"),
    ]

    /// Handles a key on the options page (`M_Options_Key`).
    ///
    /// Enter opens the keys page, toggles the console, resets to `default.cfg` or opens the video page for
    /// those lines, and otherwise steps the highlighted setting up. The left and right arrows step it down
    /// and up.
    ///
    /// - Parameters:
    ///   - key: The key that was pressed.
    ///   - context: What the menus know of the game.
    ///   - interpreter: The command interpreter whose variables the settings change.
    ///   - effects: The effects to add the page's sounds and commands to.
    mutating func pressOptions(
        _ key: Key, context: MenuContext, interpreter: inout CommandInterpreter, effects: inout Effects
    ) {
        switch key {
        case .escape: open(.main, context: context)
        case .enter:
            playsEnterSound = true
            switch optionsCursor {
            case 0: open(.keys, context: context)
            case 1: effects.togglesConsole = true
            case 2: effects.commands = ["exec default.cfg\n"]
            case 15: open(.video, context: context)
            default: adjustSetting(by: 1, interpreter: &interpreter, effects: &effects)
            }
        case .upArrow, .downArrow:
            Self.move(&optionsCursor, by: key == .downArrow ? 1 : -1, count: Self.optionsCount, effects: &effects)
        case .leftArrow: adjustSetting(by: -1, interpreter: &interpreter, effects: &effects)
        case .rightArrow: adjustSetting(by: 1, interpreter: &interpreter, effects: &effects)
        default: break
        }
    }

    /// Changes the setting on the highlighted line (`M_AdjustSliders`).
    ///
    /// Sliders step and are clamped to their range; the other lines toggle. `Cvar_SetValue` writes a number
    /// with `%f`, so these do too.
    ///
    /// - Parameters:
    ///   - step: The direction to move a slider: 1 for up and -1 for down. A toggle ignores it.
    ///   - interpreter: The command interpreter whose variables are read and set.
    ///   - effects: The effects to add `menu3.wav` to.
    private mutating func adjustSetting(by step: Float, interpreter: inout CommandInterpreter, effects: inout Effects) {
        effects.sounds.append("misc/menu3.wav")
        let variables = interpreter.variables
        func number(_ name: String) -> Float { QuakeNumber.value(of: variables.value(named: name) ?? "0") }
        func set(_ name: String, _ value: Float) {
            interpreter.setVariable(named: name, to: String(format: "%f", Double(value)))
        }
        switch optionsCursor {
        case 3: set("viewsize", min(max(number("viewsize") + step * 10, 30), 120))
        case 4: set("gamma", min(max(number("gamma") - step * 0.05, 0.5), 1))
        case 5: set("sensitivity", min(max(number("sensitivity") + step * 0.5, 1), 11))
        case 6: set("bgmvolume", min(max(number("bgmvolume") + step * 0.1, 0), 1))
        case 7: set("volume", min(max(number("volume") + step * 0.1, 0), 1))
        case 8:
            let speed: Float = number("cl_forwardspeed") > 200 ? 200 : 400
            set("cl_forwardspeed", speed)
            set("cl_backspeed", speed)
        case 9: set("m_pitch", -number("m_pitch"))
        case 10: set("lookspring", number("lookspring") == 0 ? 1 : 0)
        case 11: set("lookstrafe", number("lookstrafe") == 0 ? 1 : 0)
        case 12: set("cl_wheelweapons", number("cl_wheelweapons") == 0 ? 1 : 0)
        case 13: set("crosshair", number("crosshair") == 0 ? 1 : 0)
        case 14: set("snd_spatial", number("snd_spatial") == 0 ? 1 : 0)
        default: break
        }
    }

    /// Handles a key on the keys page (`M_Keys_Key`).
    ///
    /// Enter starts grabbing a key for the highlighted action, after clearing its bindings if it already has
    /// two. While grabbing, the next key is bound unless it is Escape or the backquote. Backspace and Delete
    /// clear the action's bindings.
    ///
    /// - Parameters:
    ///   - key: The key that was pressed.
    ///   - context: What the menus know of the game.
    ///   - interpreter: The command interpreter whose key bindings are read and cleared.
    ///   - effects: The effects to add the sounds and the `bind` command to.
    mutating func pressKeys(
        _ key: Key, context: MenuContext, interpreter: inout CommandInterpreter, effects: inout Effects
    ) {
        let command = Self.bindableActions[keysCursor].command
        if isGrabbingKey {
            effects.sounds.append("misc/menu1.wav")
            if key != .escape, key.number != UInt8(ascii: "`") {
                effects.firstCommands = ["bind \"\(key.name)\" \"\(command)\"\n"]
            }
            isGrabbingKey = false
            return
        }
        switch key {
        case .escape: open(.options, context: context)
        case .leftArrow, .upArrow, .downArrow, .rightArrow:
            let step = key == .leftArrow || key == .upArrow ? -1 : 1
            Self.move(&keysCursor, by: step, count: Self.bindableActions.count, effects: &effects)
        case .enter:
            effects.sounds.append("misc/menu2.wav")
            if Self.keys(boundTo: command, in: interpreter.bindings).count == 2 {
                Self.unbind(command, in: &interpreter)
            }
            isGrabbingKey = true
        case .backspace, .delete:
            effects.sounds.append("misc/menu2.wav")
            Self.unbind(command, in: &interpreter)
        default: break
        }
    }

    /// Returns the first two keys whose binding starts with `command` (`M_FindKeysForCommand`).
    ///
    /// ```swift
    /// let keys = MenuSystem.keys(boundTo: "+jump", in: interpreter.bindings)
    /// ```
    ///
    /// - Parameters:
    ///   - command: The command to look for, such as `+attack`.
    ///   - bindings: The key bindings to search, in key-number order.
    /// - Returns: Up to two keys, lowest number first; empty if none is bound.
    static func keys(boundTo command: String, in bindings: KeyBindings) -> [Key] {
        Array((0...255).map { Key(number: UInt8($0)) }.filter { bindings[$0]?.hasPrefix(command) == true }.prefix(2))
    }

    /// Clears every binding that starts with `command` (`M_UnbindCommand`).
    ///
    /// - Parameters:
    ///   - command: The command to look for, such as `+attack`.
    ///   - interpreter: The command interpreter whose key bindings are changed.
    private static func unbind(_ command: String, in interpreter: inout CommandInterpreter) {
        for key in (0...255).map({ Key(number: UInt8($0)) }) where interpreter.bindings[key]?.hasPrefix(command) == true
        {
            interpreter.unbind(key)
        }
    }
}
