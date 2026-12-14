// SPDX-License-Identifier: GPL-2.0-or-later
// Names follow id Software's WinQuake progdefs.h (globalvars_t, entvars_t).

/// The globals the engine itself reads or writes, resolved by name when a program loads.
///
/// Each is optional so small test programs need not declare them all; code that needs one calls
/// `require` and gets `missingDefinition` if the program lacks it.
///
/// A ``VirtualMachine`` makes one when it is created and keeps it as `systemGlobals`. The members are
/// handles into the machine's global memory, so reading one costs no name lookup.
///
/// ```swift
/// let selfEntity = try require(machine.systemGlobals.selfEntity, "self")
/// machine.globals[selfEntity] = entity
/// ```
struct SystemGlobals: Sendable {
    /// The `self` global: the entity whose function is running.
    let selfEntity: GlobalVariable<EntityID>?

    /// The `time` global: the game time in seconds.
    let time: GlobalVariable<Float>?

    /// The `v_forward` global: the forward vector that `makevectors` sets.
    let forward: GlobalVariable<SIMD3<Float>>?

    /// The `v_right` global: the right vector that `makevectors` sets.
    let right: GlobalVariable<SIMD3<Float>>?

    /// The `v_up` global: the up vector that `makevectors` sets.
    let up: GlobalVariable<SIMD3<Float>>?

    /// Creates the handles by looking each name up in a program.
    ///
    /// A global the program doesn't declare, or declares with another type, becomes `nil`.
    ///
    /// - Parameter program: The program whose definitions to search.
    init(_ program: QuakeProgram) {
        selfEntity = try? program.global("self")
        time = try? program.global("time")
        forward = try? program.global("v_forward")
        right = try? program.global("v_right")
        up = try? program.global("v_up")
    }
}

/// The entity fields the virtual machine itself reads or writes.
///
/// A ``VirtualMachine`` makes one when it is created and keeps it as `systemFields`. Each member is a
/// handle to a field by name, which is `nil` when the program doesn't declare that field with a
/// matching type, so code that needs one calls `require`.
///
/// ```swift
/// let anglesField = try require(machine.systemFields.angles, "angles")
/// var angles = machine.entities[entity, anglesField]
/// ```
struct SystemFields: Sendable {
    /// The `model` field: the name of the entity's model, as a string.
    let model: EntityField<StringReference>?

    /// The `modelindex` field: the entity's index in the model precache.
    let modelIndex: EntityField<Float>?

    /// The `takedamage` field: whether, and how, the entity takes damage.
    let takeDamage: EntityField<Float>?

    /// The `colormap` field: the colour translation applied to the entity's skin.
    let colormap: EntityField<Float>?

    /// The `skin` field: the model skin number.
    let skin: EntityField<Float>?

    /// The `frame` field: the model animation frame.
    let frame: EntityField<Float>?

    /// The `origin` field: the entity's position in the world.
    let origin: EntityField<SIMD3<Float>>?

    /// The `angles` field: the entity's pitch, yaw and roll in degrees.
    let angles: EntityField<SIMD3<Float>>?

    /// The `nextthink` field: the game time at which the entity's `think` function runs next.
    let nextThink: EntityField<Float>?

    /// The `solid` field: how the entity collides.
    let solid: EntityField<Float>?

    /// The `think` field: the function to run when `nextthink` arrives.
    let think: EntityField<FunctionReference>?

    /// The `ideal_yaw` field: the yaw, in degrees, that `changeyaw` turns the entity toward.
    let idealYaw: EntityField<Float>?

    /// The `yaw_speed` field: the most degrees `changeyaw` turns the entity in one call.
    let yawSpeed: EntityField<Float>?

    /// Creates the handles by looking each name up in a program.
    ///
    /// A field the program doesn't declare, or declares with another type, becomes `nil`.
    ///
    /// - Parameter program: The program whose definitions to search.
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
///
/// - Parameters:
///   - definition: A handle from ``SystemGlobals`` or ``SystemFields``, or `nil` if the program lacks it.
///   - name: The QuakeC name of the definition, reported in the error.
/// - Returns: `definition`, unwrapped.
/// - Throws: ``VirtualMachineError/Fault/missingDefinition(_:)`` when `definition` is `nil`.
func require<Definition>(_ definition: Definition?, _ name: String) throws(VirtualMachineError.Fault) -> Definition {
    guard let definition else { throw .missingDefinition(name) }
    return definition
}
