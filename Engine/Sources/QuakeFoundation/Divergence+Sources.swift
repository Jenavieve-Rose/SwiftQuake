// SPDX-License-Identifier: GPL-2.0-or-later

extension Divergence {
    /// Where WinQuake 1.09 implements its side, as `WinQuake/<file> <function>`.
    public var winQuakeSource: String {
        switch self {
        case .randomRange: "WinQuake/pr_cmds.c PF_random"
        case .engineFieldDefinitions: "WinQuake/pr_edict.c PR_LoadProgs"
        case .externalEntityFiles: "WinQuake/model.c Mod_LoadEntities"
        case .signonStatics: "WinQuake/pr_cmds.c PF_makestatic, PF_ambientsound"
        case .rotatedBrushBounds: "WinQuake/world.c SV_LinkEdict"
        case .aliasModelBounds: "WinQuake/pr_cmds.c PF_setmodel"
        case .analyticPhysics: "WinQuake/sv_phys.c SV_AddGravity; WinQuake/sv_user.c SV_UserFriction"
        case .bounceDownSlopes: "WinQuake/sv_phys.c SV_Physics_Toss"
        case .elevatorContacts: "WinQuake/sv_phys.c SV_PushMove"
        case .fastPushMove: "WinQuake/sv_phys.c SV_PushMove"
        case .iterativeHullTrace: "WinQuake/world.c SV_RecursiveHullCheck"
        case .alwaysRun: "WinQuake/cl_input.c CL_BaseMove"
        case .doublePrecisionPlanes: "WinQuake/world.c SV_HullPointContents, SV_RecursiveHullCheck"
        case .extensionSkipsUnstick: "WinQuake/sv_phys.c SV_WalkMove"
        case .autoaim: "WinQuake/pr_cmds.c sv_aim, PF_aim"
        case .scriptedParticles: "WinQuake/r_part.c R_DrawParticles"
        case .autoPitch: "WinQuake/view.c V_DriftPitch"
        case .loopbackAngles: "WinQuake/cl_input.c CL_SendMove"
        case .angleRounding: "WinQuake/common.c MSG_WriteAngle"
        case .entityReuse: "WinQuake/pr_edict.c ED_Alloc"
        }
    }

    /// Where vkQuake 1.37 implements its side, as `vkQuake/Quake/<file> <function or cvar>` at the pinned commit.
    public var vkQuakeSource: String {
        switch self {
        case .randomRange: "vkQuake/Quake/pr_cmds.c PF_random"
        case .engineFieldDefinitions: "vkQuake/Quake/pr_edict.c PR_MergeEngineFieldDefs"
        case .externalEntityFiles: "vkQuake/Quake/gl_model.c external_ents, Mod_LoadEntities"
        case .signonStatics:
            "vkQuake/Quake/pr_cmds.c PF_sv_makestatic, PF_sv_ambientsound; vkQuake/Quake/sv_main.c SV_SendPrespawnStatics"
        case .rotatedBrushBounds: "vkQuake/Quake/world.c SV_LinkEdict"
        case .aliasModelBounds: "vkQuake/Quake/pr_cmds.c sv_gameplayfix_setmodelrealbox, SetModelSize"
        case .analyticPhysics:
            "vkQuake/Quake/sv_phys.c sv_analyticphysics, SV_AddGravity; vkQuake/Quake/sv_user.c SV_UserFriction"
        case .bounceDownSlopes: "vkQuake/Quake/sv_phys.c sv_gameplayfix_bouncedownslopes, SV_Physics_Toss"
        case .elevatorContacts: "vkQuake/Quake/sv_phys.c sv_gameplayfix_elevators, SV_PushMove"
        case .fastPushMove: "vkQuake/Quake/sv_phys.c sv_fastpushmove, SV_Physics"
        case .iterativeHullTrace: "vkQuake/Quake/world.c sv_fte_recursivehullckeck, SV_RecursiveHullCheck"
        case .alwaysRun: "vkQuake/Quake/cl_input.c cl_alwaysrun, CL_BaseMove"
        case .doublePrecisionPlanes:
            "vkQuake/Quake/mathlib.h DoublePrecisionDotProduct; vkQuake/Quake/world.c SV_SlowRecursiveHullCheck"
        case .extensionSkipsUnstick: "vkQuake/Quake/sv_phys.c SV_WalkMove"
        case .autoaim: "vkQuake/Quake/pr_cmds.c sv_aim, PF_aim"
        case .scriptedParticles: "vkQuake/Quake/r_part_fte.c r_fteparticles, PScript_UpdateParticlesSetupTask"
        case .autoPitch: "vkQuake/Quake/view.c v_autopitch, V_DriftPitch"
        case .loopbackAngles: "vkQuake/Quake/net_loop.c Loop_Connect; vkQuake/Quake/cl_input.c CL_SendMove"
        case .angleRounding: "vkQuake/Quake/common.c MSG_WriteAngle"
        case .entityReuse: "vkQuake/Quake/pr_edict.c ED_Alloc, ED_AddToFreeList"
        }
    }
}
