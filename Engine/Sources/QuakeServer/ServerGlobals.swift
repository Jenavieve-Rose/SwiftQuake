// SPDX-License-Identifier: GPL-2.0-or-later
// Names follow id Software's WinQuake progdefs.h (globalvars_t).
import QuakeVM

/// The globals the server reads and writes, resolved by name when a level starts.
///
/// A progs program declares its global variables and the functions the engine calls by name. When a
/// level loads the server looks each one up once and keeps the handle here, so setting `time` or calling
/// `PlayerPreThink` each frame doesn't search by name. Every global is required: a program that lacks one
/// can't run a level.
///
/// Each member's comment gives the global's QuakeC name in brackets.
///
/// ```swift
/// let globals = try ServerGlobals(program)
/// machine.globals[globals.time] = Float(time)
/// ```
struct ServerGlobals: Sendable {
    /// The number of spawn parameters, `NUM_SPAWN_PARMS`: values a player carries from level to level.
    static let spawnParameterCount = 16

    /// The entity the running function acts for (`self`).
    let selfEntity: GlobalVariable<EntityID>

    /// The other entity involved, such as the one that touched ``selfEntity`` (`other`).
    let other: GlobalVariable<EntityID>

    /// The server's time, in seconds (`time`).
    let time: GlobalVariable<Float>

    /// The length of the current frame, in seconds (`frametime`).
    let frameTime: GlobalVariable<Float>

    /// The number of frames in which every entity checks for triggers, even if it hasn't moved
    /// (`force_retouch`).
    ///
    /// QuakeC sets it to 2 after it creates a trigger, and the server counts it down each frame.
    let forceRetouch: GlobalVariable<Float>

    /// The level's name, such as `e1m1` (`mapname`).
    let mapName: GlobalVariable<StringReference>

    /// The `deathmatch` setting, in which 0 means no deathmatch.
    let deathmatch: GlobalVariable<Float>

    /// The `coop` setting, in which 0 means no cooperative play.
    let coop: GlobalVariable<Float>

    /// Flags kept from level to level, which record the finished episodes (`serverflags`).
    let serverFlags: GlobalVariable<Float>

    /// The number of secrets in the level (`total_secrets`).
    let totalSecrets: GlobalVariable<Float>

    /// The number of monsters in the level (`total_monsters`).
    let totalMonsters: GlobalVariable<Float>

    /// The number of secrets found (`found_secrets`).
    let foundSecrets: GlobalVariable<Float>

    /// The number of monsters killed (`killed_monsters`).
    let killedMonsters: GlobalVariable<Float>

    /// The values a player carries from level to level: `parm1` to `parm16`.
    ///
    /// Index 0 is `parm1`. There are ``spawnParameterCount`` of them.
    let spawnParameters: [GlobalVariable<Float>]

    /// The `v_forward` vector, set by the `makevectors` builtin.
    let forward: GlobalVariable<SIMD3<Float>>

    /// A flag that is 1 when the whole of the last trace was inside solid (`trace_allsolid`).
    let traceAllSolid: GlobalVariable<Float>

    /// A flag that is 1 when the last trace started inside solid (`trace_startsolid`).
    let traceStartSolid: GlobalVariable<Float>

    /// How far the last trace got: 0 at its start, 1 if nothing was hit (`trace_fraction`).
    let traceFraction: GlobalVariable<Float>

    /// Where the last trace stopped, in world units (`trace_endpos`).
    let traceEnd: GlobalVariable<SIMD3<Float>>

    /// The normal of the plane the last trace hit (`trace_plane_normal`).
    let traceNormal: GlobalVariable<SIMD3<Float>>

    /// The distance of the plane the last trace hit from the world's origin (`trace_plane_dist`).
    let traceDistance: GlobalVariable<Float>

    /// The entity the last trace hit, or the world (`trace_ent`).
    let traceEntity: GlobalVariable<EntityID>

    /// A flag that is 1 when the last trace passed through open space (`trace_inopen`).
    let traceInOpen: GlobalVariable<Float>

    /// A flag that is 1 when the last trace passed through liquid (`trace_inwater`).
    let traceInWater: GlobalVariable<Float>

    /// The client that receives what QuakeC writes with `MSG_ONE` (`msg_entity`).
    let messageEntity: GlobalVariable<EntityID>

    /// The function the server runs at the start of every frame (`StartFrame`).
    let startFrame: GlobalVariable<FunctionReference>

    /// The function the server runs for each player before moving them (`PlayerPreThink`).
    let playerPreThink: GlobalVariable<FunctionReference>

    /// The function the server runs for each player after moving them (`PlayerPostThink`).
    let playerPostThink: GlobalVariable<FunctionReference>

    /// The function that runs when a player uses the `kill` command (`ClientKill`).
    let clientKill: GlobalVariable<FunctionReference>

    /// The function that runs when a player joins the level (`ClientConnect`).
    let clientConnect: GlobalVariable<FunctionReference>

    /// The function that places a player in the level (`PutClientInServer`).
    ///
    /// The server sets ``spawnParameters`` before it runs this.
    let putClientInServer: GlobalVariable<FunctionReference>

    /// The function that runs when a player leaves (`ClientDisconnect`).
    let clientDisconnect: GlobalVariable<FunctionReference>

    /// The function that sets ``spawnParameters`` for a player new to the server (`SetNewParms`).
    let setNewParameters: GlobalVariable<FunctionReference>

    /// The `SetChangeParms` function.
    let setChangeParameters: GlobalVariable<FunctionReference>

    /// Creates the table by looking up every global and function in `program`.
    ///
    /// - Parameter program: The loaded progs program whose definitions are searched by name.
    /// - Throws: `VirtualMachineError.Fault` when `program` lacks a required global.
    init(_ program: QuakeProgram) throws(VirtualMachineError.Fault) {
        selfEntity = try program.global("self")
        other = try program.global("other")
        time = try program.global("time")
        frameTime = try program.global("frametime")
        forceRetouch = try program.global("force_retouch")
        mapName = try program.global("mapname")
        deathmatch = try program.global("deathmatch")
        coop = try program.global("coop")
        serverFlags = try program.global("serverflags")
        totalSecrets = try program.global("total_secrets")
        totalMonsters = try program.global("total_monsters")
        foundSecrets = try program.global("found_secrets")
        killedMonsters = try program.global("killed_monsters")
        var parameters: [GlobalVariable<Float>] = []
        for number in 1...Self.spawnParameterCount {
            parameters.append(try program.global("parm\(number)"))
        }
        spawnParameters = parameters
        forward = try program.global("v_forward")
        traceAllSolid = try program.global("trace_allsolid")
        traceStartSolid = try program.global("trace_startsolid")
        traceFraction = try program.global("trace_fraction")
        traceEnd = try program.global("trace_endpos")
        traceNormal = try program.global("trace_plane_normal")
        traceDistance = try program.global("trace_plane_dist")
        traceEntity = try program.global("trace_ent")
        traceInOpen = try program.global("trace_inopen")
        traceInWater = try program.global("trace_inwater")
        messageEntity = try program.global("msg_entity")
        startFrame = try program.global("StartFrame")
        playerPreThink = try program.global("PlayerPreThink")
        playerPostThink = try program.global("PlayerPostThink")
        clientKill = try program.global("ClientKill")
        clientConnect = try program.global("ClientConnect")
        putClientInServer = try program.global("PutClientInServer")
        clientDisconnect = try program.global("ClientDisconnect")
        setNewParameters = try program.global("SetNewParms")
        setChangeParameters = try program.global("SetChangeParms")
    }
}
