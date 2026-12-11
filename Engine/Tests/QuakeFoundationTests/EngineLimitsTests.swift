// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeFoundation
import Testing

@Suite("Engine limits")
struct EngineLimitsTests {
    @Test("Classic limits are WinQuake 1.09's constants and overflow behaviour")
    func classicIsWinQuake() {
        let limits = EngineProfile.classic.limits
        let expected: [(EngineLimits.Limit, Int, EngineLimits.Overflow)] = [
            (limits.entities, 600, .hostError),  // quakedef.h MAX_EDICTS; pr_edict.c ED_Alloc Sys_Error
            (limits.models, 256, .programError),  // quakedef.h MAX_MODELS; pr_cmds.c PF_precache_model
            (limits.sounds, 256, .programError),  // quakedef.h MAX_SOUNDS; pr_cmds.c PF_precache_sound
            (limits.callDepth, 32, .programError),  // pr_exec.c MAX_STACK_DEPTH; PR_EnterFunction
            (limits.localStack, 2048, .programError),  // pr_exec.c LOCALSTACK_SIZE
            (limits.datagram, 1024, .truncate),  // quakedef.h MAX_DATAGRAM; sv_main.c SV_WriteEntitiesToClient
            (limits.reliableMessage, 8192, .dropClient),  // net.h NET_MAXMESSAGE; sv_main.c SV_SendClientMessages
            (limits.signon, 8192, .hostError),  // server.h signon_buf; common.c SZ_GetSpace
            (limits.clientEntities, 600, .hostError),  // cl_main.c CL_EntityNum Host_Error
            (limits.staticEntities, 128, .hostError),  // client.h MAX_STATIC_ENTITIES; cl_parse.c
            (limits.visibleEntities, 256, .truncate),  // client.h MAX_VISEDICTS; cl_main.c CL_RelinkEntities
            (limits.particles, 2048, .truncate),  // r_part.c MAX_PARTICLES
            (limits.dynamicLights, 32, .replaceFirst),  // client.h MAX_DLIGHTS; cl_main.c CL_AllocDlight
            (limits.beams, 24, .refuseWithMessage),  // client.h MAX_BEAMS; cl_tent.c CL_ParseBeam
            (limits.soundChannels, 128, .refuseWithMessage),  // sound.h MAX_CHANNELS; snd_dma.c
            (limits.temporaryEntities, 64, .truncate),  // client.h MAX_TEMP_ENTITIES; cl_tent.c CL_NewTempEntity
            (limits.entityLeaves, 16, .truncate),  // progs.h MAX_ENT_LEAFS; world.c SV_FindTouchedLeafs
            (limits.edges, 2400, .truncate),  // r_shared.h NUMSTACKEDGES
            (limits.surfaces, 800, .truncate),  // r_shared.h NUMSTACKSURFACES
            (limits.spans, 3000, .truncate),  // r_shared.h MAXSPANS
        ]
        for (index, (limit, capacity, overflow)) in expected.enumerated() {
            #expect(limit.capacity == capacity, "limit \(index)")
            #expect(limit.overflow == overflow, "limit \(index)")
        }
    }

    @Test("Extended never lowers a classic cap and keeps the overflow kind unless storage grows")
    func extendedWidensClassic() {
        let classic = EngineLimits.classic
        let extended = EngineLimits.extended
        let pairs: [KeyPath<EngineLimits, EngineLimits.Limit>] = [
            \.entities, \.models, \.sounds, \.callDepth, \.localStack, \.datagram, \.reliableMessage, \.signon,
            \.clientEntities, \.staticEntities, \.visibleEntities, \.particles, \.dynamicLights, \.beams,
            \.soundChannels, \.temporaryEntities, \.entityLeaves, \.edges, \.surfaces, \.spans,
        ]
        for path in pairs {
            #expect(extended[keyPath: path].capacity >= classic[keyPath: path].capacity, "\(path)")
            if extended[keyPath: path].overflow != .grows {
                #expect(extended[keyPath: path].overflow == classic[keyPath: path].overflow, "\(path)")
            }
        }
        #expect(extended.entities.capacity == 32000)
        #expect(extended.models.capacity == 8192)
        #expect(extended.datagram.capacity == 64000)
        // vkQuake client.h and progs.h.
        #expect(extended.dynamicLights.capacity == 64 && extended.beams.capacity == 32)
        #expect(extended.temporaryEntities.capacity == 256 && extended.entityLeaves.capacity == 32)
    }

    @Test("Shared protocol constants read the classic profile")
    func protocolReadsProfile() {
        #expect(QuakeProtocol.maximumDatagram == EngineProfile.classic.limits.datagram.capacity)
        #expect(QuakeProtocol.maximumMessage == EngineProfile.classic.limits.reliableMessage.capacity)
        #expect(EngineProfile.classic.defaultProtocol == 15)
        #expect(EngineProfile.extended.defaultProtocol == 15)
    }
}
