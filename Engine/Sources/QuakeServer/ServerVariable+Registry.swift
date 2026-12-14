// SPDX-License-Identifier: GPL-2.0-or-later
// Declares the server's console variables for the registry (2.0 Phase 12). Defaults and flags follow WinQuake's
// sv_main.c, sv_phys.c, sv_user.c, pr_cmds.c and host.c.
import QuakeCommands

extension ServerVariable {
    /// The variable as the registry holds it: a number, announced to every player when WinQuake's is.
    public var consoleVariable: ConsoleVariable {
        ConsoleVariable(
            rawValue, defaultValue: defaultValue, kind: kind, flags: isAnnounced ? .announce : [], help: help)
    }

    /// How the console treats the variable's value: an on-or-off toggle for the flag variables, a number otherwise.
    private var kind: ConsoleVariable.Kind {
        switch self {
        case .noStep, .pausable, .cheats: .toggle
        default: .number
        }
    }

    /// The one-line description the console shows for the variable.
    private var help: String {
        switch self {
        case .gravity: "Downward acceleration in units a second squared"
        case .friction: "How quickly a player on the ground slows down"
        case .edgeFriction: "Friction multiplier at a ledge"
        case .stopSpeed: "Below this speed friction stops a player outright"
        case .maximumVelocity: "The fastest any entity may move on an axis"
        case .noStep: "1 stops players stepping up stairs"
        case .maximumSpeed: "A player's top running speed"
        case .acceleration: "How quickly a player reaches running speed"
        case .idealPitchScale: "How far the view tilts on slopes"
        case .aim: "Cosine of the cone the autoaim searches; 1 turns autoaim off"
        case .teamplay: "Team rules the QuakeC applies"
        case .deathmatch: "Deathmatch rules: 0 off, 1 or more for the mode"
        case .coop: "1 plays the campaign cooperatively"
        case .skill: "Difficulty of the next level: 0 easy to 3 nightmare"
        case .pausable: "Whether players may pause the game"
        case .rollAngle: "How far the view rolls when strafing"
        case .rollSpeed: "Speed at which the roll is full"
        case .campaign: "Re-release QuakeC: the campaign in play"
        case .horde: "Re-release QuakeC: horde mode"
        case .cheats: "Re-release QuakeC: allows cheat commands"
        }
    }

    /// Variables host.c registers that only the QuakeC reads.
    public static let gameRules: [ConsoleVariable] = [
        ConsoleVariable("fraglimit", defaultValue: "0", help: "Frags that end a deathmatch level; 0 for no limit"),
        ConsoleVariable("timelimit", defaultValue: "0", help: "Minutes that end a deathmatch level; 0 for no limit"),
        ConsoleVariable("noexit", defaultValue: "0", kind: .toggle, help: "1 makes level exits kill in deathmatch"),
        ConsoleVariable(
            "samelevel", defaultValue: "0", kind: .toggle, help: "1 repeats the level instead of moving on"),
        ConsoleVariable("temp1", defaultValue: "0", help: "Spare variable the QuakeC may use"),
    ]

    /// `hostname`: the server's name in the network status reply.
    public static let hostName = ConsoleVariable(
        "hostname", defaultValue: "UNNAMED", kind: .text, help: "The server's name shown to other players")
}
