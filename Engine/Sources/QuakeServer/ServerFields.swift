// SPDX-License-Identifier: GPL-2.0-or-later
// Names follow id Software's WinQuake progdefs.h (entvars_t).
import QuakeVM

/// The entity fields the server reads and writes, resolved by name when a level starts.
///
/// A program that lacks one cannot run a level, so every field but the two optional ones is
/// required: WinQuake checks the same thing with the CRC of `progdefs.h`.
struct ServerFields: Sendable {
    typealias Number = EntityField<Float>
    typealias Vector = EntityField<SIMD3<Float>>
    typealias Entity = EntityField<EntityID>
    typealias Text = EntityField<StringReference>
    typealias Function = EntityField<FunctionReference>

    let modelIndex: Number, absoluteMinimum: Vector, absoluteMaximum: Vector, localTime: Number
    let moveType: Number, solid: Number, origin: Vector, oldOrigin: Vector, velocity: Vector
    let angles: Vector, angularVelocity: Vector, punchAngle: Vector, className: Text, model: Text
    let frame: Number, skin: Number, effects: Number, minimum: Vector, maximum: Vector, size: Vector
    let touch: Function, think: Function, blocked: Function, nextThink: Number
    let groundEntity: Entity, health: Number, frags: Number, weapon: Number, weaponModel: Text
    let weaponFrame: Number, currentAmmo: Number, shells: Number, nails: Number, rockets: Number
    let cells: Number, items: Number, takeDamage: Number, chain: Entity, viewOffset: Vector
    let attackButton: Number, jumpButton: Number, impulse: Number, fixAngle: Number, viewAngle: Vector
    let idealPitch: Number, netName: Text, enemy: Entity, flags: Number, colormap: Number, team: Number
    let teleportTime: Number, armorValue: Number, waterLevel: Number, waterType: Number
    let idealYaw: Number, goalEntity: Entity, damageTaken: Number, damageSaved: Number
    let damageInflictor: Entity, owner: Entity, moveDirection: Vector, message: Text, sounds: Number
    /// Mission pack fields, looked up the way `GetEdictFieldValue` does.
    let gravity: Number?, items2: Number?

    init(_ program: QuakeProgram) throws(VirtualMachineError.Fault) {
        modelIndex = try program.field("modelindex")
        absoluteMinimum = try program.field("absmin")
        absoluteMaximum = try program.field("absmax")
        localTime = try program.field("ltime")
        moveType = try program.field("movetype")
        solid = try program.field("solid")
        origin = try program.field("origin")
        oldOrigin = try program.field("oldorigin")
        velocity = try program.field("velocity")
        angles = try program.field("angles")
        angularVelocity = try program.field("avelocity")
        punchAngle = try program.field("punchangle")
        className = try program.field("classname")
        model = try program.field("model")
        frame = try program.field("frame")
        skin = try program.field("skin")
        effects = try program.field("effects")
        minimum = try program.field("mins")
        maximum = try program.field("maxs")
        size = try program.field("size")
        touch = try program.field("touch")
        think = try program.field("think")
        blocked = try program.field("blocked")
        nextThink = try program.field("nextthink")
        groundEntity = try program.field("groundentity")
        health = try program.field("health")
        frags = try program.field("frags")
        weapon = try program.field("weapon")
        weaponModel = try program.field("weaponmodel")
        weaponFrame = try program.field("weaponframe")
        currentAmmo = try program.field("currentammo")
        shells = try program.field("ammo_shells")
        nails = try program.field("ammo_nails")
        rockets = try program.field("ammo_rockets")
        cells = try program.field("ammo_cells")
        items = try program.field("items")
        takeDamage = try program.field("takedamage")
        chain = try program.field("chain")
        viewOffset = try program.field("view_ofs")
        attackButton = try program.field("button0")
        jumpButton = try program.field("button2")
        impulse = try program.field("impulse")
        fixAngle = try program.field("fixangle")
        viewAngle = try program.field("v_angle")
        idealPitch = try program.field("idealpitch")
        netName = try program.field("netname")
        enemy = try program.field("enemy")
        flags = try program.field("flags")
        colormap = try program.field("colormap")
        team = try program.field("team")
        teleportTime = try program.field("teleport_time")
        armorValue = try program.field("armorvalue")
        waterLevel = try program.field("waterlevel")
        waterType = try program.field("watertype")
        idealYaw = try program.field("ideal_yaw")
        goalEntity = try program.field("goalentity")
        damageTaken = try program.field("dmg_take")
        damageSaved = try program.field("dmg_save")
        damageInflictor = try program.field("dmg_inflictor")
        owner = try program.field("owner")
        moveDirection = try program.field("movedir")
        message = try program.field("message")
        sounds = try program.field("sounds")
        gravity = try? program.field("gravity")
        items2 = try? program.field("items2")
    }
}
