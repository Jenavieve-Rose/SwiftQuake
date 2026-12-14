// SPDX-License-Identifier: GPL-2.0-or-later
// Names follow id Software's WinQuake progdefs.h (entvars_t).
import QuakeVM

/// The entity fields the server reads and writes, resolved by name when a level starts.
///
/// A progs program declares its entity fields by name. When the server loads a level it looks each one
/// up once and keeps the handle here, so later reads and writes of an entity's origin, health or think
/// function don't search by name. A program that lacks one cannot run a level, so every field but the
/// two optional ones is required: WinQuake checks the same thing with the CRC of `progdefs.h`.
///
/// Each member's comment gives the field's QuakeC name in brackets.
///
/// ```swift
/// let fields = try ServerFields(program)
/// let origin = machine.entities[entity, fields.origin]
/// ```
struct ServerFields: Sendable {
    /// A field holding one number.
    typealias Number = EntityField<Float>

    /// A field holding a vector of three numbers.
    typealias Vector = EntityField<SIMD3<Float>>

    /// A field holding a reference to another entity.
    typealias Entity = EntityField<EntityID>

    /// A field holding a reference to a string in the program.
    typealias Text = EntityField<StringReference>

    /// A field holding a reference to a function in the program.
    typealias Function = EntityField<FunctionReference>

    /// The model's number in the server's model list (`modelindex`).
    ///
    /// 0 means the entity has no model. The server sets it; QuakeC only reads it.
    let modelIndex: Number

    /// The lowest corner of the entity's bounding box in world units (`absmin`).
    ///
    /// Linking the entity into the world sets it from ``origin`` and ``minimum``, a little larger than the box
    /// itself.
    let absoluteMinimum: Vector

    /// The highest corner of the entity's bounding box in world units (`absmax`).
    ///
    /// Linking the entity into the world sets it from ``origin`` and ``maximum``, a little larger than the box
    /// itself.
    let absoluteMaximum: Vector

    /// The entity's own clock, in seconds (`ltime`).
    ///
    /// Doors and platforms think by this clock, which stops while something blocks them.
    let localTime: Number

    /// How the entity moves: a ``MoveType`` value (`movetype`).
    let moveType: Number

    /// How the entity collides: a `SOLID_` value (`solid`).
    let solid: Number

    /// The entity's position, in world units (`origin`).
    let origin: Vector

    /// The entity's earlier position, in world units (`oldorigin`).
    ///
    /// For a player it is the last position that wasn't stuck, which the server goes back to when the player
    /// gets stuck.
    let oldOrigin: Vector

    /// The entity's velocity, in world units per second (`velocity`).
    let velocity: Vector

    /// The entity's orientation: pitch, yaw and roll in degrees (`angles`).
    let angles: Vector

    /// The entity's rate of turning, in degrees per second (`avelocity`).
    let angularVelocity: Vector

    /// The kick added to a player's view, in degrees (`punchangle`).
    ///
    /// Weapon fire sets it, and the server lets it fade each frame.
    let punchAngle: Vector

    /// The entity's class name, which names its spawn function (`classname`).
    let className: Text

    /// The name of the entity's model (`model`).
    let model: Text

    /// The model's animation frame number (`frame`).
    let frame: Number

    /// The model's skin number (`skin`).
    let skin: Number

    /// The entity's effect flags, such as a muzzle flash or dynamic light (`effects`).
    let effects: Number

    /// The lowest corner of the bounding box, relative to ``origin`` (`mins`).
    let minimum: Vector

    /// The highest corner of the bounding box, relative to ``origin`` (`maxs`).
    let maximum: Vector

    /// The bounding box's size: ``maximum`` minus ``minimum`` (`size`).
    let size: Vector

    /// The function to run when another entity touches this one (`touch`).
    let touch: Function

    /// The function to run when ``nextThink`` arrives (`think`).
    let think: Function

    /// The function a door or platform runs when it can't push something out of its way (`blocked`).
    let blocked: Function

    /// The time at which to run ``think``, in seconds; 0 means never (`nextthink`).
    ///
    /// It is server time, except for doors and platforms, which use ``localTime``.
    let nextThink: Number

    /// The entity this one stands on (`groundentity`).
    let groundEntity: Entity

    /// The entity's health (`health`).
    let health: Number

    /// The player's score (`frags`).
    let frags: Number

    /// The player's current weapon, as one of the item flags (`weapon`).
    let weapon: Number

    /// The name of the model drawn in the player's hands (`weaponmodel`).
    let weaponModel: Text

    /// The animation frame of the model in the player's hands (`weaponframe`).
    let weaponFrame: Number

    /// The ammunition left for the current weapon (`currentammo`).
    let currentAmmo: Number

    /// The player's shells (`ammo_shells`).
    let shells: Number

    /// The player's nails (`ammo_nails`).
    let nails: Number

    /// The player's rockets (`ammo_rockets`).
    let rockets: Number

    /// The player's cells (`ammo_cells`).
    let cells: Number

    /// The player's weapons, keys and other items, one bit for each (`items`).
    let items: Number

    /// Whether and how the entity can be damaged; 0 means it can't (`takedamage`).
    let takeDamage: Number

    /// The next entity in the list that the `findradius` builtin returns (`chain`).
    let chain: Entity

    /// The eye position relative to ``origin`` (`view_ofs`).
    let viewOffset: Vector

    /// The fire button: 1 while the player holds it, otherwise 0 (`button0`).
    let attackButton: Number

    /// The jump button: 1 while the player holds it, otherwise 0 (`button2`).
    let jumpButton: Number

    /// The player's last `impulse` command, such as a weapon change (`impulse`).
    let impulse: Number

    /// A flag that makes the server set the client's view angles from ``angles`` (`fixangle`).
    ///
    /// The server clears it once it has sent the angles.
    let fixAngle: Number

    /// The direction a player looks and aims: pitch, yaw and roll in degrees (`v_angle`).
    let viewAngle: Vector

    /// The pitch that suits the slope the player stands on, in degrees (`idealpitch`).
    let idealPitch: Number

    /// The player's name (`netname`).
    let netName: Text

    /// The entity this one is fighting (`enemy`).
    let enemy: Entity

    /// The entity's `FL_` flags, such as on the ground or swimming (`flags`).
    let flags: Number

    /// The player's slot number, which picks their shirt and trouser colours; 0 means none (`colormap`).
    let colormap: Number

    /// The player's team number (`team`).
    let team: Number

    /// The time until which a player who has teleported can't walk backwards, in seconds (`teleport_time`).
    let teleportTime: Number

    /// The player's armour points (`armorvalue`).
    let armorValue: Number

    /// How deep the entity is in liquid: 0 not in, 1 feet, 2 waist, 3 eyes (`waterlevel`).
    let waterLevel: Number

    /// The contents of the liquid the entity is in, such as water or lava (`watertype`).
    let waterType: Number

    /// The yaw a monster is turning towards, in degrees (`ideal_yaw`).
    let idealYaw: Number

    /// The entity a monster walks towards: an enemy or a path corner (`goalentity`).
    let goalEntity: Entity

    /// The health lost since the last damage message to the player (`dmg_take`).
    ///
    /// Damage adds up over a frame and goes to the client as one message.
    let damageTaken: Number

    /// The damage that armour absorbed since the last damage message to the player (`dmg_save`).
    let damageSaved: Number

    /// The entity that caused the damage, which gives the direction of the view kick (`dmg_inflictor`).
    let damageInflictor: Entity

    /// The entity that launched this one, such as a missile's shooter (`owner`).
    ///
    /// The two don't collide with each other.
    let owner: Entity

    /// The direction a door moves, or a player's push out of the water (`movedir`).
    let moveDirection: Vector

    /// The entity's text: the level's title on the world, a trigger's message elsewhere (`message`).
    let message: Text

    /// A CD track number on the world; a sound choice on other entities (`sounds`).
    let sounds: Number

    /// The fraction of normal gravity that acts on the entity (`gravity`), or `nil` if the program has no such
    /// field.
    ///
    /// The mission packs declare it. 0 means normal gravity. WinQuake finds it with `GetEdictFieldValue`.
    let gravity: Number?

    /// The mission packs' extra item flags (`items2`), or `nil` if the program has no such field.
    let items2: Number?

    /// Creates the table by looking up every field in `program`.
    ///
    /// - Parameter program: The loaded progs program whose field definitions are searched by name.
    /// - Throws: `VirtualMachineError.Fault` when `program` lacks a required field.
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
