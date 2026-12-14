// SPDX-License-Identifier: GPL-2.0-or-later
// Slot numbering follows id Software's WinQuake pr_cmds.c (pr_builtin[]).

/// An engine function that QuakeC can call, named by its slot number.
///
/// A QuakeC function whose first statement is `-n` isn't bytecode: it calls slot `n` of the engine's
/// table. The raw value of a case is that slot number, in the order of WinQuake's `pr_builtin[]`
/// (`pr_cmds.c`), so the cases must stay in this order.
///
/// Slots WinQuake fills with `PF_Fixme` are the `unassigned` cases; calling one is a fault. Every other
/// case names the builtin by what it does, and ``quakeCName`` gives the name QuakeC source uses.
/// ``provider`` says which part of the engine runs it.
///
/// A builtin reads its arguments from the parameter slots of ``GlobalMemory`` and leaves its result
/// in the return slot. The signatures in the case comments are the ones `defs.qc` declares.
///
/// ```swift
/// let builtin = Builtin(rawValue: 12)    // .vectorLength
/// builtin?.quakeCName                    // "vlen"
/// builtin?.provider                      // .virtualMachine
/// ```
public enum Builtin: Int, CaseIterable, Sendable {
    /// Slot 0, which WinQuake fills with `PF_Fixme`.
    case unassigned0 = 0

    /// `makevectors(vector angles)`: writes the forward, right and up vectors of `angles` to the
    /// `v_forward`, `v_right` and `v_up` globals.
    case makeVectors

    /// `setorigin(entity e, vector o)`: moves `e` to `o` and links it into the world again.
    case setOrigin

    /// `setmodel(entity e, string m)`: gives `e` the precached model `m` and the model's bounds.
    case setModel

    /// `setsize(entity e, vector min, vector max)`: sets the bounds of `e`, relative to its origin.
    case setSize

    /// Slot 5, which WinQuake fills with `PF_Fixme`.
    case unassigned5

    /// `break()`: stops the program with the error "break statement".
    case breakpoint

    /// `random()`: returns a random number from 0 to 1.
    case random

    /// `sound(entity e, float chan, string samp, float vol, float atten)`: starts a sound on `e`.
    case sound

    /// `normalize(vector v)`: returns `v` scaled to a length of 1, or the zero vector for a zero `v`.
    case normalize

    /// `error(string e)`: ends the level with the message `e`.
    case error

    /// `objerror(string e)`: ends the level with the message `e`, as an error about `self`.
    case objectError

    /// `vlen(vector v)`: returns the length of `v`.
    case vectorLength

    /// `vectoyaw(vector v)`: returns the yaw angle `v` points along, in whole degrees from 0 to 359.
    case vectorToYaw

    /// `spawn()`: returns a new, zeroed entity.
    case spawn

    /// `remove(entity e)`: frees `e`.
    case remove

    /// `traceline(vector v1, vector v2, float nomonsters, entity forent)`: traces a line through the
    /// world and writes what it hit to the `trace_` globals.
    case traceLine

    /// `checkclient()`: returns a client that `self` could see, or the world when there is none.
    case checkClient

    /// `find(entity start, .string fld, string match)`: returns the next entity after `start` whose
    /// field `fld` equals `match`, or the world when there is none.
    case find

    /// `precache_sound(string s)`: adds a sound to the level's sound list and returns `s`.
    case precacheSound

    /// `precache_model(string s)`: adds a model to the level's model list and returns `s`.
    case precacheModel

    /// `stuffcmd(entity client, string s)`: sends `s` to a client to run as console commands.
    case stuffCommand

    /// `findradius(vector org, float rad)`: returns a chain of the entities within `rad` units of
    /// `org`.
    case findRadius

    /// `bprint(string s)`: prints `s` on every client's console.
    case broadcastPrint

    /// `sprint(entity client, string s)`: prints `s` on one client's console.
    case clientPrint

    /// `dprint(string s)`: a developer message, which WinQuake prints on the console only when
    /// `developer` is set.
    case developerPrint

    /// `ftos(float f)`: returns `f` as text in the shared temporary string.
    case floatToString

    /// `vtos(vector v)`: returns `v` as text in the shared temporary string.
    case vectorToString

    /// `coredump()`: a debugging dump of every entity, which WinQuake prints on the console.
    case coreDump

    /// `traceon()`: turns on statement tracing.
    case traceOn

    /// `traceoff()`: turns off statement tracing.
    case traceOff

    /// `eprint(entity e)`: a debugging dump of the fields of `e`, which WinQuake prints on the console.
    case entityPrint

    /// `walkmove(float yaw, float dist)`: tries to walk `self` `dist` units along `yaw` and returns
    /// whether it moved.
    case walkMove

    /// Slot 33, which WinQuake fills with `PF_Fixme`.
    case unassigned33

    /// `droptofloor()`: drops `self` onto the floor below it and returns whether it landed.
    case dropToFloor

    /// `lightstyle(float style, string value)`: sets the brightness pattern of a light style.
    case lightStyle

    /// `rint(float v)`: returns `v` rounded to the nearest whole number, halves away from zero.
    case roundToInteger

    /// `floor(float v)`: returns the largest whole number that isn't above `v`.
    case floor

    /// `ceil(float v)`: returns the smallest whole number that isn't below `v`.
    case ceiling

    /// Slot 39, which WinQuake fills with `PF_Fixme`.
    case unassigned39

    /// `checkbottom(entity e)`: returns whether `e` has ground under it.
    case checkBottom

    /// `pointcontents(vector v)`: returns what the world holds at `v`: empty space, solid, water,
    /// slime, lava or sky.
    case pointContents

    /// Slot 42, which WinQuake fills with `PF_Fixme`.
    case unassigned42

    /// `fabs(float f)`: returns `f` without its sign.
    case absoluteValue

    /// `aim(entity e, float speed)`: returns the direction `e` should fire in, nudged towards a
    /// target near its line of sight.
    case aim

    /// `cvar(string s)`: returns the value of the console variable `s` as a number.
    case consoleVariable

    /// `localcmd(string s)`: adds `s` to the host's own console commands.
    case localCommand

    /// `nextent(entity e)`: returns the next entity in use after `e`, or the world after the last.
    case nextEntity

    /// `particle(vector o, vector d, float color, float count)`: starts a burst of particles.
    case particle

    /// `ChangeYaw()`: turns `self` towards its `ideal_yaw` by at most `yaw_speed` degrees.
    case changeYaw

    /// Slot 50, which WinQuake fills with `PF_Fixme`.
    case unassigned50

    /// `vectoangles(vector v)`: returns the pitch and yaw `v` points along, in whole degrees.
    case vectorToAngles

    /// `WriteByte(float to, float f)`: writes `f` as an unsigned byte to the message `to` selects.
    case writeByte

    /// `WriteChar(float to, float f)`: writes `f` as a signed byte to the message `to` selects.
    case writeChar

    /// `WriteShort(float to, float f)`: writes `f` as a 16-bit integer to the message `to` selects.
    case writeShort

    /// `WriteLong(float to, float f)`: writes `f` as a 32-bit integer to the message `to` selects.
    case writeLong

    /// `WriteCoord(float to, float f)`: writes `f` as a coordinate to the message `to` selects.
    case writeCoordinate

    /// `WriteAngle(float to, float f)`: writes `f` as an angle to the message `to` selects.
    case writeAngle

    /// `WriteString(float to, string s)`: writes `s` to the message `to` selects.
    case writeString

    /// `WriteEntity(float to, entity e)`: writes the number of `e` to the message `to` selects.
    case writeEntity

    /// Slot 60, which WinQuake fills with `PF_Fixme`.
    case unassigned60

    /// Slot 61, which WinQuake fills with `PF_Fixme`.
    case unassigned61

    /// Slot 62, which WinQuake fills with `PF_Fixme`.
    case unassigned62

    /// Slot 63, which WinQuake fills with `PF_Fixme`.
    case unassigned63

    /// Slot 64, which WinQuake fills with `PF_Fixme`.
    case unassigned64

    /// Slot 65, which WinQuake fills with `PF_Fixme`.
    case unassigned65

    /// Slot 66, which WinQuake fills with `PF_Fixme`.
    case unassigned66

    /// `movetogoal(float step)`: moves `self` `step` units towards its goal entity, going round
    /// what is in the way.
    case moveToGoal

    /// `precache_file(string s)`: returns `s` and does nothing else.
    case precacheFile

    /// `makestatic(entity e)`: writes `e` to the sign-on message as scenery, then frees it.
    case makeStatic

    /// `changelevel(string s)`: asks the host to change to the level `s`.
    case changeLevel

    /// Slot 71, which WinQuake fills with `PF_Fixme`.
    case unassigned71

    /// `cvar_set(string var, string val)`: sets the console variable `var` to `val`.
    case setConsoleVariable

    /// `centerprint(entity client, string s)`: prints `s` in the middle of one client's screen.
    case centerPrint

    /// `ambientsound(vector pos, string samp, float vol, float atten)`: writes a looping sound at a
    /// fixed point to the sign-on message.
    case ambientSound

    /// `precache_model2(string s)`: a second slot for `precache_model`, for the registered game's
    /// models.
    case precacheModel2

    /// `precache_sound2(string s)`: a second slot for `precache_sound`, for the registered game's
    /// sounds.
    case precacheSound2

    /// `precache_file2(string s)`: a second slot for `precache_file`.
    case precacheFile2

    /// `setspawnparms(entity e)`: copies the spawn parameters saved for the client `e` into the
    /// `parm` globals.
    case setSpawnParameters

    /// The part of the engine that runs a builtin.
    ///
    /// A ``BuiltinProvider`` uses this to decide which builtins it runs itself and which it passes on.
    /// ``Builtin/provider`` gives the value for each builtin.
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

    /// The part of the engine that runs the builtin.
    ///
    /// The ``Provider/none`` builtins are the `unassigned` slots. A builtin that isn't one of those and
    /// isn't run by the virtual machine or the collision world belongs to the server.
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
    ///
    /// The second precache slots share the name of the first, so `precacheModel2` is
    /// `"precache_model"`. An unassigned slot has no name and gives `#` followed by its slot number,
    /// such as `"#5"`.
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
