// SPDX-License-Identifier: GPL-2.0-or-later
// Names follow id Software's WinQuake progdefs.h (entvars_t); the flag value follows server.h.

/// The entity fields the level spawner and its builtins read or write, resolved once by name.
///
/// Each is optional so test programs need not declare them all.
///
/// ``LevelSpawner`` and ``LevelBuiltins`` each make one from the level's program. A property is `nil`
/// when the program doesn't declare the field; code that needs it asks for it with `require`, which
/// reports the missing field's name. The properties are named for the `entvars_t` members they find,
/// spelled out where WinQuake abbreviates (`minimum` for `mins`).
///
/// ```swift
/// let fields = LevelFields(program)
/// machine.entities[entity, try require(fields.origin, "origin")] = SIMD3<Float>(0, 0, 64)
/// ```
struct LevelFields: Sendable {
    /// `FL_ITEM`: items get a larger touch box.
    static let itemFlag = 256

    /// The `classname` field: the name of the entity's spawn function.
    let className: EntityField<StringReference>?

    /// The `spawnflags` field: the map's bit flags, including those that keep an entity out of a skill.
    let spawnFlags: EntityField<Float>?

    /// The `model` field: the name of the entity's model.
    let model: EntityField<StringReference>?

    /// The `modelindex` field: the model's position in the model precache.
    let modelIndex: EntityField<Float>?

    /// The `solid` field: how the entity collides.
    let solid: EntityField<Float>?

    /// The `movetype` field: how the entity moves.
    let moveType: EntityField<Float>?

    /// The `origin` field: the entity's position in the world.
    let origin: EntityField<SIMD3<Float>>?

    /// The `angles` field: the entity's orientation.
    let angles: EntityField<SIMD3<Float>>?

    /// The `mins` field: the low corner of the entity's bounds, relative to its origin.
    let minimum: EntityField<SIMD3<Float>>?

    /// The `maxs` field: the high corner of the entity's bounds, relative to its origin.
    let maximum: EntityField<SIMD3<Float>>?

    /// The `size` field: the bounds' extent, `maxs` minus `mins`.
    let size: EntityField<SIMD3<Float>>?

    /// The `absmin` field: the low corner of the entity's bounds in the world.
    let absoluteMinimum: EntityField<SIMD3<Float>>?

    /// The `absmax` field: the high corner of the entity's bounds in the world.
    let absoluteMaximum: EntityField<SIMD3<Float>>?

    /// The `flags` field: the entity's state bits, such as ``itemFlag``.
    let flags: EntityField<Float>?

    /// The `frame` field: the entity's current model frame.
    let frame: EntityField<Float>?

    /// The `colormap` field: the entity's colour map selection.
    let colormap: EntityField<Float>?

    /// The `skin` field: the entity's skin number.
    let skin: EntityField<Float>?

    /// The `effects` field: the entity's effect bits, such as its glows.
    ///
    /// It is read only when `makestatic` queues a static entity's state under the extended profile
    /// (``LevelBuiltins/entityState(of:in:)``).
    let effects: EntityField<Float>?

    /// Creates the field set by looking each field up by name in a program.
    ///
    /// A field the program doesn't declare becomes `nil` instead of an error.
    ///
    /// - Parameter program: The QuakeC program whose entity fields to look up.
    init(_ program: QuakeProgram) {
        className = try? program.field("classname")
        spawnFlags = try? program.field("spawnflags")
        model = try? program.field("model")
        modelIndex = try? program.field("modelindex")
        solid = try? program.field("solid")
        moveType = try? program.field("movetype")
        origin = try? program.field("origin")
        angles = try? program.field("angles")
        minimum = try? program.field("mins")
        maximum = try? program.field("maxs")
        size = try? program.field("size")
        absoluteMinimum = try? program.field("absmin")
        absoluteMaximum = try? program.field("absmax")
        flags = try? program.field("flags")
        frame = try? program.field("frame")
        colormap = try? program.field("colormap")
        skin = try? program.field("skin")
        effects = try? program.field("effects")
    }
}
