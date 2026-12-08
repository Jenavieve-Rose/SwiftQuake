// SPDX-License-Identifier: GPL-2.0-or-later
// Names follow id Software's WinQuake progdefs.h (globalvars_t).
import QuakeVM

/// The globals the server reads and writes, resolved by name when a level starts.
struct ServerGlobals: Sendable {
    /// `NUM_SPAWN_PARMS`: values a player carries from level to level.
    static let spawnParameterCount = 16

    let selfEntity: GlobalVariable<EntityID>, other: GlobalVariable<EntityID>
    let time: GlobalVariable<Float>, frameTime: GlobalVariable<Float>, forceRetouch: GlobalVariable<Float>
    let mapName: GlobalVariable<StringReference>, deathmatch: GlobalVariable<Float>, coop: GlobalVariable<Float>
    let serverFlags: GlobalVariable<Float>, totalSecrets: GlobalVariable<Float>
    let totalMonsters: GlobalVariable<Float>, foundSecrets: GlobalVariable<Float>
    let killedMonsters: GlobalVariable<Float>, spawnParameters: [GlobalVariable<Float>]
    let forward: GlobalVariable<SIMD3<Float>>
    let traceAllSolid: GlobalVariable<Float>, traceStartSolid: GlobalVariable<Float>
    let traceFraction: GlobalVariable<Float>, traceEnd: GlobalVariable<SIMD3<Float>>
    let traceNormal: GlobalVariable<SIMD3<Float>>, traceDistance: GlobalVariable<Float>
    let traceEntity: GlobalVariable<EntityID>, traceInOpen: GlobalVariable<Float>
    let traceInWater: GlobalVariable<Float>, messageEntity: GlobalVariable<EntityID>
    /// The functions the engine calls by name.
    let startFrame: GlobalVariable<FunctionReference>, playerPreThink: GlobalVariable<FunctionReference>
    let playerPostThink: GlobalVariable<FunctionReference>, clientKill: GlobalVariable<FunctionReference>
    let clientConnect: GlobalVariable<FunctionReference>, putClientInServer: GlobalVariable<FunctionReference>
    let clientDisconnect: GlobalVariable<FunctionReference>, setNewParameters: GlobalVariable<FunctionReference>
    let setChangeParameters: GlobalVariable<FunctionReference>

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
