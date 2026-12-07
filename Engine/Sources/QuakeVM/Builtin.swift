// SPDX-License-Identifier: GPL-2.0-or-later
// Slot numbering follows id Software's WinQuake pr_cmds.c (pr_builtin[]).

/// The engine functions QuakeC can call, by slot number. A QuakeC function whose first
/// statement is `-n` calls slot `n`.
///
/// Slots WinQuake fills with `PF_Fixme` are `unassigned`; calling one is a fault.
public enum Builtin: Int, CaseIterable, Sendable {
    case unassigned0 = 0
    case makeVectors, setOrigin, setModel, setSize
    case unassigned5
    case breakpoint, random, sound, normalize, error, objectError, vectorLength, vectorToYaw
    case spawn, remove, traceLine, checkClient, find, precacheSound, precacheModel
    case stuffCommand, findRadius, broadcastPrint, clientPrint, developerPrint
    case floatToString, vectorToString, coreDump, traceOn, traceOff, entityPrint, walkMove
    case unassigned33
    case dropToFloor, lightStyle, roundToInteger, floor, ceiling
    case unassigned39
    case checkBottom, pointContents
    case unassigned42
    case absoluteValue, aim, consoleVariable, localCommand, nextEntity, particle, changeYaw
    case unassigned50
    case vectorToAngles
    case writeByte, writeChar, writeShort, writeLong, writeCoordinate, writeAngle, writeString, writeEntity
    case unassigned60, unassigned61, unassigned62, unassigned63, unassigned64, unassigned65, unassigned66
    case moveToGoal, precacheFile, makeStatic, changeLevel
    case unassigned71
    case setConsoleVariable, centerPrint, ambientSound, precacheModel2, precacheSound2, precacheFile2
    case setSpawnParameters

    /// Who implements a builtin.
    public enum Provider: Sendable {
        /// `VirtualMachine` itself: math, strings and entity bookkeeping.
        case virtualMachine
        /// The server: models, sounds, messages, console and level state.
        case server
        /// The server's collision world (Phase 6).
        case world
        /// No function; calling the slot is a fault.
        case none
    }

    public var provider: Provider {
        switch self {
        case .unassigned0, .unassigned5, .unassigned33, .unassigned39, .unassigned42, .unassigned50,
            .unassigned60, .unassigned61, .unassigned62, .unassigned63, .unassigned64, .unassigned65,
            .unassigned66, .unassigned71:
            .none
        case .makeVectors, .breakpoint, .random, .normalize, .error, .vectorLength, .vectorToYaw, .spawn,
            .remove, .find, .floatToString, .vectorToString, .traceOn, .traceOff, .roundToInteger, .floor,
            .ceiling, .absoluteValue, .nextEntity, .changeYaw, .vectorToAngles:
            .virtualMachine
        case .traceLine, .checkClient, .walkMove, .dropToFloor, .checkBottom, .pointContents, .aim, .moveToGoal:
            .world
        default:
            .server
        }
    }

    /// The name QuakeC source gives the builtin, as in `defs.qc`.
    public var quakeCName: String {
        switch self {
        case .makeVectors: "makevectors"
        case .setOrigin: "setorigin"
        case .setModel: "setmodel"
        case .setSize: "setsize"
        case .breakpoint: "break"
        case .objectError: "objerror"
        case .vectorLength: "vlen"
        case .vectorToYaw: "vectoyaw"
        case .traceLine: "traceline"
        case .checkClient: "checkclient"
        case .precacheSound, .precacheSound2: "precache_sound"
        case .precacheModel, .precacheModel2: "precache_model"
        case .precacheFile, .precacheFile2: "precache_file"
        case .stuffCommand: "stuffcmd"
        case .findRadius: "findradius"
        case .broadcastPrint: "bprint"
        case .clientPrint: "sprint"
        case .developerPrint: "dprint"
        case .floatToString: "ftos"
        case .vectorToString: "vtos"
        case .coreDump: "coredump"
        case .traceOn: "traceon"
        case .traceOff: "traceoff"
        case .entityPrint: "eprint"
        case .walkMove: "walkmove"
        case .dropToFloor: "droptofloor"
        case .lightStyle: "lightstyle"
        case .roundToInteger: "rint"
        case .ceiling: "ceil"
        case .checkBottom: "checkbottom"
        case .pointContents: "pointcontents"
        case .absoluteValue: "fabs"
        case .consoleVariable: "cvar"
        case .localCommand: "localcmd"
        case .nextEntity: "nextent"
        case .changeYaw: "ChangeYaw"
        case .vectorToAngles: "vectoangles"
        case .writeByte: "WriteByte"
        case .writeChar: "WriteChar"
        case .writeShort: "WriteShort"
        case .writeLong: "WriteLong"
        case .writeCoordinate: "WriteCoord"
        case .writeAngle: "WriteAngle"
        case .writeString: "WriteString"
        case .writeEntity: "WriteEntity"
        case .moveToGoal: "movetogoal"
        case .makeStatic: "makestatic"
        case .changeLevel: "changelevel"
        case .setConsoleVariable: "cvar_set"
        case .centerPrint: "centerprint"
        case .ambientSound: "ambientsound"
        case .setSpawnParameters: "setspawnparms"
        default: provider == .none ? "#\(rawValue)" : String(describing: self)
        }
    }
}
