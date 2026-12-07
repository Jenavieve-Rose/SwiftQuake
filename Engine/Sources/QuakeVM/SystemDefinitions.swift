// SPDX-License-Identifier: GPL-2.0-or-later
// Names follow id Software's WinQuake progdefs.h (globalvars_t, entvars_t).

/// The globals the engine itself reads or writes, resolved by name when a program loads.
///
/// Each is optional so small test programs need not declare them all; code that needs one calls
/// `require` and gets `missingDefinition` if the program lacks it.
struct SystemGlobals: Sendable {
    let selfEntity: GlobalVariable<EntityID>?
    let time: GlobalVariable<Float>?
    let forward: GlobalVariable<SIMD3<Float>>?
    let right: GlobalVariable<SIMD3<Float>>?
    let up: GlobalVariable<SIMD3<Float>>?

    init(_ program: QuakeProgram) {
        selfEntity = try? program.global("self")
        time = try? program.global("time")
        forward = try? program.global("v_forward")
        right = try? program.global("v_right")
        up = try? program.global("v_up")
    }
}

/// The entity fields the virtual machine itself reads or writes.
struct SystemFields: Sendable {
    let model: EntityField<StringReference>?
    let modelIndex: EntityField<Float>?
    let takeDamage: EntityField<Float>?
    let colormap: EntityField<Float>?
    let skin: EntityField<Float>?
    let frame: EntityField<Float>?
    let origin: EntityField<SIMD3<Float>>?
    let angles: EntityField<SIMD3<Float>>?
    let nextThink: EntityField<Float>?
    let solid: EntityField<Float>?
    let think: EntityField<FunctionReference>?
    let idealYaw: EntityField<Float>?
    let yawSpeed: EntityField<Float>?

    init(_ program: QuakeProgram) {
        model = try? program.field("model")
        modelIndex = try? program.field("modelindex")
        takeDamage = try? program.field("takedamage")
        colormap = try? program.field("colormap")
        skin = try? program.field("skin")
        frame = try? program.field("frame")
        origin = try? program.field("origin")
        angles = try? program.field("angles")
        nextThink = try? program.field("nextthink")
        solid = try? program.field("solid")
        think = try? program.field("think")
        idealYaw = try? program.field("ideal_yaw")
        yawSpeed = try? program.field("yaw_speed")
    }
}

/// Unwraps a system definition, or names the one the program is missing.
func require<Definition>(_ definition: Definition?, _ name: String) throws(VirtualMachineError.Fault) -> Definition {
    guard let definition else { throw .missingDefinition(name) }
    return definition
}
