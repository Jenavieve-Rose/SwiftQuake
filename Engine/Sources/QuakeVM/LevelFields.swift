// SPDX-License-Identifier: GPL-2.0-or-later
// Names follow id Software's WinQuake progdefs.h (entvars_t); the flag value follows server.h.

/// The entity fields the level spawner and its builtins read or write, resolved once by name.
/// Each is optional so test programs need not declare them all.
struct LevelFields: Sendable {
    /// `FL_ITEM`: items get a larger touch box.
    static let itemFlag = 256

    let className: EntityField<StringReference>?
    let spawnFlags: EntityField<Float>?
    let model: EntityField<StringReference>?
    let modelIndex: EntityField<Float>?
    let solid: EntityField<Float>?
    let moveType: EntityField<Float>?
    let origin: EntityField<SIMD3<Float>>?
    let angles: EntityField<SIMD3<Float>>?
    let minimum: EntityField<SIMD3<Float>>?
    let maximum: EntityField<SIMD3<Float>>?
    let size: EntityField<SIMD3<Float>>?
    let absoluteMinimum: EntityField<SIMD3<Float>>?
    let absoluteMaximum: EntityField<SIMD3<Float>>?
    let flags: EntityField<Float>?
    let frame: EntityField<Float>?
    let colormap: EntityField<Float>?
    let skin: EntityField<Float>?
    let effects: EntityField<Float>?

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
