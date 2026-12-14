// SPDX-License-Identifier: GPL-2.0-or-later
// Entity and level handling follows id Software's WinQuake cl_parse.c (CL_ParseUpdate, CL_ParseBaseline,
// CL_ParseStatic, CL_ParseClientdata, CL_ParseServerInfo) and view.c (V_ParseDamage).
import QuakeAssets
import QuakeFoundation

extension GameClient {
    /// The number of server entities this level's client accepts, which every entity number is below
    /// (`MAX_EDICTS`).
    ///
    /// It is WinQuake's 600, or vkQuake's 32,000 under the extended profile. Without a ``levelProfile`` it is
    /// ``maximumEntities``.
    var entityCapacity: Int { levelProfile?.limits.clientEntities.capacity ?? Self.maximumEntities }

    /// The entity number that static entities are numbered from, so they never collide with server entities.
    ///
    /// It equals ``entityCapacity``, so it depends on the level's profile. Beam segments are numbered from
    /// ``EffectsSystem/beamSegmentBase``, which is higher still.
    var staticEntityBase: Int { entityCapacity }

    /// Starts a new level from the server's description (`CL_ParseServerInfo`).
    ///
    /// The client forgets the old level, loads the new level's models and sounds, keeps only the world as an
    /// entity, and prints the level's banner and name to the console.
    ///
    /// ``levelProfile`` decides how the map is read and how many particles, lights and beams the effects can
    /// hold. Without one, the effects get WinQuake's limits, and the map is read by the classic rules, or by
    /// the extended rules when only they can read it.
    ///
    /// - Parameter info: The server-info message: level name, player count, game type and precache lists.
    /// - Throws: Any error loading the level's assets.
    mutating func startLevel(_ info: ServerInfo) throws {
        levelCount += 1
        let world = try ClientWorld(info: info, assets: assets, generation: levelCount, profile: levelProfile)
        state = ClientState()
        state.world = world
        state.maximumClients = info.maximumClients
        state.gameType = info.gameType
        state.scores = Array(repeating: PlayerScore(), count: info.maximumClients)
        var worldEntity = ClientEntity(id: 0)
        worldEntity.pose.model = 1
        state.entities = [worldEntity]
        effects.removeAll(limits: (levelProfile ?? .classic).limits)
        view.levelStarted()
        // The console's level banner: a divider in the console font, then the name in gold.
        appendPrinted("\n\n\u{1d}" + String(repeating: "\u{1e}", count: 35) + "\u{1f}\n\n")
        appendPrinted("\u{2}\(info.levelName)\n")
        for name in world.missingSounds { appendPrinted("Couldn't load sound/\(name)\n") }
    }

    /// Makes sure entity `number` exists, growing the list as `CL_EntityNum` does.
    ///
    /// - Parameter number: The entity number, from 0 to ``entityCapacity`` less one.
    /// - Throws: `ProtocolViolation` when `number` is out of range.
    private mutating func ensureEntity(_ number: Int) throws {
        _ = try requireEntity(number)
        while state.entities.count <= number {
            state.entities.append(ClientEntity(id: state.entities.count))
        }
    }

    /// Records an entity's baseline (`CL_ParseBaseline`).
    ///
    /// - Parameters:
    ///   - baseline: What the entity looks like when it spawns.
    ///   - number: The entity number.
    /// - Throws: `ProtocolViolation` when the model, colormap or entity number is out of range.
    mutating func setBaseline(_ baseline: EntityState, of number: Int) throws {
        try requireModel(baseline.model)
        try requireColormap(baseline.colormap)
        try ensureEntity(number)
        state.entities[number].baseline = baseline
    }

    /// Adds an entity that never moves, such as a torch (`CL_ParseStatic`).
    ///
    /// Static entities are numbered from ``staticEntityBase`` and always use the normal colours. WinQuake
    /// stops at 128 of them (`MAX_STATIC_ENTITIES`). Under the extended profile the list grows without a
    /// limit, as vkQuake's does.
    ///
    /// - Parameter baseline: The static entity's state.
    /// - Throws: `ProtocolViolation` when the model is out of range, or when the level isn't under the
    ///   extended profile and already has ``ClientState/maximumStaticEntities``.
    mutating func spawnStatic(_ baseline: EntityState) throws {
        // vkQuake grows its list of statics; WinQuake stops at 128.
        guard
            levelProfile?.limits.staticEntities.overflow == .grows
                || state.staticEntities.count < ClientState.maximumStaticEntities
        else {
            throw ProtocolViolation("too many static entities")
        }
        try requireModel(baseline.model)
        var pose = EntityPose(id: staticEntityBase + state.staticEntities.count, state: baseline)
        pose.colormap = 0  // `CL_ParseStatic` always draws statics with the normal colours.
        state.staticEntities.append(StaticEntity(pose: pose, leaves: staticLeaves(of: pose)))
    }

    /// Returns the world leaves a static entity's model bounds reach (`R_AddEfrags`).
    ///
    /// - Parameter pose: The static entity's pose, placed in the world.
    /// - Returns: The numbers of the leaves the entity touches, or none when the model is unknown.
    private func staticLeaves(of pose: EntityPose) -> [Int] {
        guard let world = state.world, let model = world.models[pose.model] else { return [] }
        let bounds: BSPBounds
        switch model {
        case .alias:
            bounds = BSPBounds(minimum: SIMD3(repeating: -16), maximum: SIMD3(repeating: 16))
        case .sprite(let sprite):
            let half = SIMD3(
                Float(sprite.maximumWidth / 2), Float(sprite.maximumWidth / 2), Float(sprite.maximumHeight / 2))
            bounds = BSPBounds(minimum: -half, maximum: half)
        case .worldBrush(let submodel):
            bounds = world.map.submodels[submodel].cullingBounds
        case .brush(let map):
            bounds = map.world.cullingBounds
        }
        let placed = BSPBounds(minimum: pose.origin + bounds.minimum, maximum: pose.origin + bounds.maximum)
        return world.map.leaves(touching: placed)
    }

    /// Applies one entity update from a server message (`CL_ParseUpdate`).
    ///
    /// The first update of a level completes sign-on. The entity's previous and latest origins and angles
    /// shift along by one, so the relink step can interpolate. An entity that missed the last message, or
    /// whose model changes to none, snaps to the new place instead.
    ///
    /// - Parameter update: The flags and fields that changed since the entity's baseline.
    /// - Throws: `ProtocolViolation` when the entity, model or colormap is out of range.
    mutating func applyUpdate(_ update: EntityUpdate) throws {
        if signOn == Self.signedOn - 1 {  // The first update completes sign-on.
            signOn = Self.signedOn
            replyToSignOn()
        }
        try ensureEntity(update.entity)
        var entity = state.entities[update.entity]
        let next = update.applied(to: entity.baseline)
        try requireModel(next.model)
        try requireColormap(next.colormap)
        // An entity that missed the previous message snaps instead of interpolating.
        var snaps = entity.messageTime != state.previousServerTime
        entity.messageTime = state.serverTime
        if next.model != entity.pose.model {
            if next.model == 0 {
                snaps = true
            } else if state.world?.models[next.model]?.hasRandomSync == true {
                entity.pose.syncBase = Float(random.next() & 0x7fff) / 0x7fff
            } else {
                entity.pose.syncBase = 0
            }
        }
        entity.pose.model = next.model
        entity.pose.frame = next.frame
        entity.pose.colormap = next.colormap
        entity.pose.skin = next.skin
        entity.pose.effects = next.effects
        entity.previousOrigin = entity.latestOrigin
        entity.previousAngles = entity.latestAngles
        entity.latestOrigin = next.origin
        entity.latestAngles = next.angles
        if update.flags.contains(.noInterpolation) { entity.forcesLink = true }
        if snaps {
            entity.previousOrigin = next.origin
            entity.previousAngles = next.angles
            entity.pose.origin = next.origin
            entity.pose.angles = next.angles
            entity.forcesLink = true
        }
        state.entities[update.entity] = entity
    }

    /// Applies the player's own status from a server message (`CL_ParseClientdata`).
    ///
    /// Updates the view height, velocity, punch angles, items, ground and water flags and the statistics.
    /// Items that are new since the last message record the time they were picked up.
    ///
    /// - Parameter data: The client-data message.
    /// - Throws: `ProtocolViolation` when the weapon model is out of range.
    mutating func applyClientData(_ data: ClientData) throws {
        try requireModel(data.weaponModel)
        state.viewHeight = data.viewHeight
        state.idealPitch = data.idealPitch
        state.previousVelocity = state.latestVelocity
        state.latestVelocity = data.velocity
        state.punchAngles = data.punchAngles
        let pickedUp = data.items.subtracting(state.items)
        for bit in 0..<ItemFlags.bitCount where pickedUp.contains(ItemFlags(rawValue: 1 << bit)) {
            state.itemPickupTimes[bit] = state.time
        }
        state.items = data.items
        state.isOnGround = data.isOnGround
        state.isInWater = data.isInWater
        state.stats[.weaponFrame] = data.weaponFrame
        state.stats[.armor] = data.armor
        state.stats[.weapon] = data.weaponModel
        state.stats[.health] = data.health
        state.stats[.ammo] = data.ammo
        state.stats[.shells] = data.ammoCounts[0]
        state.stats[.nails] = data.ammoCounts[1]
        state.stats[.rockets] = data.ammoCounts[2]
        state.stats[.cells] = data.ammoCounts[3]
        // CL_ParseClientdata: with a mission pack the byte is the weapon's bit number.
        state.stats[.activeWeapon] =
            assets.files.missionPack == nil
            ? data.activeWeapon : Int(Int32(bitPattern: 1 << UInt32(data.activeWeapon & 31)))
    }

    /// Applies a hit on the player: the face flinches, the screen flashes red and the view is kicked away
    /// from the source (`V_ParseDamage`).
    ///
    /// - Parameters:
    ///   - armor: The damage the armour took.
    ///   - blood: The damage the player's health took.
    ///   - source: Where the damage came from, in world units.
    mutating func applyDamage(armor: Int, blood: Int, from source: SIMD3<Float>) {
        let strength = max(10, Float(blood) * 0.5 + Float(armor) * 0.5)
        state.faceFlinchTime = state.time + 0.2
        var flash = state[shift: .damage]
        flash.percent = min(150, Int(Float(flash.percent) + 3 * strength))
        flash.color =
            if armor > blood { SIMD3(200, 100, 100) } else if armor > 0 { SIMD3(220, 50, 50) } else { SIMD3(255, 0, 0) }
        state[shift: .damage] = flash
        let viewer = state.entities.indices.contains(state.viewEntity) ? state.entities[state.viewEntity].pose : nil
        view.kick(strength: strength, from: source, viewer: viewer ?? EntityPose(id: state.viewEntity))
    }
}
