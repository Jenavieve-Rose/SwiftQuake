// SPDX-License-Identifier: GPL-2.0-or-later
// Collision follows id Software's WinQuake world.c (SV_HullForEntity, SV_ClipMoveToEntity,
// SV_ClipToLinks, SV_MoveBounds, SV_Move, SV_PointContents, SV_TestEntityPosition, SV_LinkEdict,
// SV_FindTouchedLeafs) and mathlib.c (BoxOnPlaneSide).
import QuakeAssets
import QuakeFoundation
import QuakeVM

/// The level's solid geometry and where every entity sits in it.
///
/// Every query reads only the map and the entity fields it is given; nothing here runs QuakeC.
///
/// The type holds the map's hulls for tracing, and an ``AreaTree`` that files each linked entity by its
/// bounds so that a trace only considers entities near its path. Entities live in an `EntityStore` that
/// the caller passes to each query; the only state kept here is where each entity is filed
/// (``areas`` and ``touchedLeaves``), which ``link(_:in:)`` and ``unlink(_:)`` change.
///
/// The level's profile is fixed when the value is made. The classic profile collides exactly as WinQuake
/// does. The extended profile takes vkQuake's side in three places: how a box is swept
/// (``tracesIteratively``), how distances to slanted planes are measured (``HullPlane/measuresInDouble``) and
/// how many leaves an entity is recorded in (``maximumLeavesPerEntity``).
///
/// ```swift
/// var world = CollisionWorld(map: map, fields: fields)
/// world.link(entity, in: &store)
/// let trace = try world.move(
///     from: origin, minimum: mins, maximum: maxs, to: origin + velocity * frameTime,
///     kind: .normal, passing: entity, in: store)
/// if trace.fraction < 1 { velocity = .zero }
/// ```
struct CollisionWorld: Sendable {

    /// The loaded level whose planes, leaves and submodels the queries read.
    let map: BSPMap

    /// The hulls of every brush submodel of ``map``, which traces sweep boxes through.
    let hulls: MapHulls

    /// The hulls of the brush models that come from files of their own, by model index.
    ///
    /// ``addBrushModels(_:)`` fills it as the level's spawn functions precache them.
    private(set) var modelHulls: [Int: MapHulls] = [:]

    /// The offsets of the entity fields the queries read, such as `origin`, `solid` and `absmin`.
    let fields: ServerFields

    /// A Boolean value that indicates whether boxes are swept with FTE's iterative trace, as in vkQuake.
    ///
    /// It is `true` under the extended profile (ledger L11), where ``clipMove(to:from:minimum:maximum:to:in:)``
    /// uses ``ClipHull/iterativeTrace(from:to:)``. Under the classic profile it uses
    /// ``ClipHull/trace(from:to:)``, which follows WinQuake's `SV_RecursiveHullCheck`.
    let tracesIteratively: Bool

    /// The most world leaves an entity is recorded in (`MAX_ENT_LEAFS` in `progs.h`).
    ///
    /// It is WinQuake's 16 under the classic profile and vkQuake's 32 under the extended one. Leaves found
    /// after that are left out.
    let maximumLeavesPerEntity: Int

    /// The profile the level runs under, which ``addBrushModels(_:)`` needs to make more hulls.
    let profile: EngineProfile

    /// The tree that files each linked entity under the area node its bounds fit.
    private(set) var areas: AreaTree

    /// The visible world leaves, numbered from 0, that each entity's bounds touch.
    private(set) var touchedLeaves: [EntityID: [Int]] = [:]

    /// Creates a collision world with no entities linked.
    ///
    /// The area tree covers the world model's culling bounds.
    ///
    /// - Parameters:
    ///   - map: The loaded level.
    ///   - fields: The offsets of the entity fields the queries read.
    ///   - profile: The profile the level runs under, which chooses the trace, the precision of plane
    ///     distances and the number of leaves recorded for an entity.
    init(map: BSPMap, fields: ServerFields, profile: EngineProfile = .classic) {
        self.map = map
        self.fields = fields
        self.profile = profile
        hulls = MapHulls(map, profile: profile)
        tracesIteratively = profile.follows(.iterativeHullTrace)
        maximumLeavesPerEntity = profile.limits.entityLeaves.capacity
        let bounds = map.world.cullingBounds
        areas = AreaTree(minimum: bounds.minimum, maximum: bounds.maximum)
    }

    /// Makes the hulls of brush models that come from files of their own, if they aren't made yet.
    ///
    /// The server calls it after each model is precached, with all the models so far.
    ///
    /// - Parameter models: The brush models by model index (`LevelBuiltins.brushModels`).
    mutating func addBrushModels(_ models: [Int: BSPMap]) {
        for (index, model) in models where modelHulls[index] == nil {
            modelHulls[index] = MapHulls(model, profile: profile)
        }
    }

    // MARK: Points

    /// Returns what fills a point of the world, with currents reported as water.
    ///
    /// This is `SV_PointContents` (`world.c`). Only the world's own geometry is tested, not entities.
    ///
    /// ```swift
    /// if world.pointContents(at: eyes).rawValue <= BSPContents.water.rawValue { isUnderwater = true }
    /// ```
    ///
    /// - Parameter point: The point to look up, in world units.
    /// - Returns: The contents of the leaf holding `point`; `.water` for any of the current contents.
    func pointContents(at point: SIMD3<Float>) -> BSPContents {
        let contents = truePointContents(at: point)
        return (BSPContents.currentDown.rawValue...BSPContents.current0.rawValue).contains(contents.rawValue)
            ? .water : contents
    }

    /// Returns what fills a point of the world, leaving currents as they are.
    ///
    /// - Parameter point: The point to look up, in world units.
    /// - Returns: The contents of the leaf holding `point`, including the current contents that
    ///   ``pointContents(at:)`` reports as water.
    func truePointContents(at point: SIMD3<Float>) -> BSPContents {
        hulls.worldPointHull.contents(at: point)
    }

    // MARK: Traces

    /// Returns the hull to sweep a box through for one entity, and the offset into the hull's coordinates.
    ///
    /// This is `SV_HullForEntity` (`world.c`). A brush-model entity (`SOLID_BSP`) uses its submodel's hull,
    /// chosen by the box's size. Any other entity gets a box hull as big as its own bounds grown by the
    /// moving box. Subtract the offset from a position to get it in the hull's coordinates.
    ///
    /// - Parameters:
    ///   - entity: The entity to collide with.
    ///   - boxMinimum: The moving box's lowest corner, relative to its origin.
    ///   - boxMaximum: The moving box's highest corner, relative to its origin.
    ///   - store: The entities, read for `entity`'s solidity, bounds, model and origin.
    /// - Returns: The hull and the offset to subtract from positions before tracing it.
    /// - Throws: `VirtualMachineError.Fault.programError` when a `SOLID_BSP` entity isn't `MOVETYPE_PUSH`, or
    ///   when its model isn't a brush model.
    func hull(
        of entity: EntityID, boxMinimum: SIMD3<Float>, boxMaximum: SIMD3<Float>, in store: EntityStore
    ) throws(VirtualMachineError.Fault) -> (hull: ClipHull, offset: SIMD3<Float>) {
        guard store.solid(entity, fields) == .bsp else {
            let hull = ClipHull.box(
                minimum: store[entity, fields.minimum] - boxMaximum, maximum: store[entity, fields.maximum] - boxMinimum
            )
            return (hull, store[entity, fields.origin])
        }
        guard store.moveType(entity, fields) == .push else { throw .programError("SOLID_BSP without MOVETYPE_PUSH") }
        let modelIndex = Int(store[entity, fields.modelIndex].truncatedToInt32)
        let size = boxMaximum - boxMinimum
        let hull: ClipHull
        if (1...hulls.submodelCount).contains(modelIndex) {
            hull = hulls.hull(ofSubmodel: modelIndex - 1, forBoxSize: size)
        } else if let model = modelHulls[modelIndex] {
            hull = model.hull(ofSubmodel: 0, forBoxSize: size)
        } else {
            throw .programError("MOVETYPE_PUSH with a non bsp model")
        }
        return (hull, hull.clipMinimum - boxMinimum + store[entity, fields.origin])
    }

    /// Returns the result of sweeping a box against one entity alone.
    ///
    /// This is `SV_ClipMoveToEntity` (`world.c`). The returned trace is in world coordinates and names
    /// `entity` when the box hit it or started inside it. The hull is swept with WinQuake's recursive trace,
    /// or with vkQuake's iterative one when ``tracesIteratively`` is `true`.
    ///
    /// - Parameters:
    ///   - entity: The entity to sweep against; `.world` for the map itself.
    ///   - start: The box's origin before the move, in world units.
    ///   - minimum: The box's lowest corner, relative to its origin.
    ///   - maximum: The box's highest corner, relative to its origin.
    ///   - end: The box's origin after the move if nothing is in the way.
    ///   - store: The entities, read for `entity`'s fields.
    /// - Returns: The trace: how far the box got as a fraction of the move, where it stopped, and the plane
    ///   it hit.
    /// - Throws: Whatever ``hull(of:boxMinimum:boxMaximum:in:)`` throws for `entity`.
    func clipMove(
        to entity: EntityID, from start: SIMD3<Float>, minimum: SIMD3<Float>, maximum: SIMD3<Float>,
        to end: SIMD3<Float>, in store: EntityStore
    ) throws(VirtualMachineError.Fault) -> TraceResult {
        let (hull, offset) = try hull(of: entity, boxMinimum: minimum, boxMaximum: maximum, in: store)
        var result =
            tracesIteratively
            ? hull.iterativeTrace(from: start - offset, to: end - offset)
            : hull.trace(from: start - offset, to: end - offset)
        if result.fraction != 1 {
            result.endPosition += offset
        } else {
            result.endPosition = end
        }
        if result.fraction < 1 || result.startSolid { result.entity = entity }
        return result
    }

    /// Returns the first thing a moving box hits on its way through the world and every solid entity near it.
    ///
    /// This is `SV_Move` (`world.c`). `passing` is never hit, nor are entities it owns or that own it.
    /// WinQuake passes the world when QuakeC traces from no entity, so those traces also skip everything
    /// the world owns.
    ///
    /// ```swift
    /// let trace = try world.move(
    ///     from: origin, minimum: mins, maximum: maxs, to: target, kind: .normal, passing: entity, in: store)
    /// if let hit = trace.entity { touch(hit) }
    /// ```
    ///
    /// - Parameters:
    ///   - start: The box's origin before the move, in world units.
    ///   - minimum: The box's lowest corner, relative to its origin.
    ///   - maximum: The box's highest corner, relative to its origin.
    ///   - end: The box's origin after the move if nothing is in the way.
    ///   - kind: What the move collides with; see ``MoveKind``.
    ///   - passing: The entity that is moving, which the box ignores along with the entities it owns and
    ///     that own it.
    ///   - store: The entities that can be hit.
    /// - Returns: The trace: how far the box got as a fraction of the move, where it stopped, the plane it
    ///   hit and the entity it hit.
    /// - Throws: `VirtualMachineError.Fault.programError` when a hull can't be chosen for an entity or an
    ///   entity of the area tree is a trigger.
    func move(
        from start: SIMD3<Float>, minimum: SIMD3<Float>, maximum: SIMD3<Float>, to end: SIMD3<Float>,
        kind: MoveKind, passing: EntityID, in store: EntityStore
    ) throws(VirtualMachineError.Fault) -> TraceResult {
        var clip = MoveClip(
            start: start, end: end, minimum: minimum, maximum: maximum, kind: kind, passing: passing,
            trace: try clipMove(to: .world, from: start, minimum: minimum, maximum: maximum, to: end, in: store))
        if kind == .missile {
            clip.monsterMinimum = SIMD3(repeating: -15)
            clip.monsterMaximum = SIMD3(repeating: 15)
        }
        for axis in 0..<3 {
            let (low, high) = end[axis] > start[axis] ? (start[axis], end[axis]) : (end[axis], start[axis])
            clip.boxMinimum[axis] = low + clip.monsterMinimum[axis] - 1
            clip.boxMaximum[axis] = high + clip.monsterMaximum[axis] + 1
        }
        try clipToLinks(node: 0, &clip, in: store)
        return clip.trace
    }

    /// Returns `true` if an entity's box at its own origin is stuck in something; otherwise, `false`.
    ///
    /// This is `SV_TestEntityPosition` (`world.c`): a move of zero length that reports whether it started
    /// in solid.
    ///
    /// ```swift
    /// if try world.isStuck(entity, in: store) { tryNudging(entity) }
    /// ```
    ///
    /// - Parameters:
    ///   - entity: The entity to test, using its origin and bounds.
    ///   - store: The entities that can block it.
    /// - Returns: Whether the entity's box starts inside solid.
    /// - Throws: Whatever ``move(from:minimum:maximum:to:kind:passing:in:)`` throws.
    func isStuck(_ entity: EntityID, in store: EntityStore) throws(VirtualMachineError.Fault) -> Bool {
        let origin = store[entity, fields.origin]
        let trace = try move(
            from: origin, minimum: store[entity, fields.minimum], maximum: store[entity, fields.maximum], to: origin,
            kind: .normal, passing: entity, in: store)
        return trace.startSolid
    }

    /// Clips the move against the solid entities of one area node and the nodes below it.
    ///
    /// This is `SV_ClipToLinks` (`world.c`). It only descends into a child when the move's bounds reach
    /// that side of the node's split.
    ///
    /// - Parameters:
    ///   - index: The index in ``areas`` of the node to start at; 0 is the root.
    ///   - clip: The move in progress, whose trace is replaced when a nearer hit is found.
    ///   - store: The entities that can be hit.
    /// - Throws: `VirtualMachineError.Fault.programError` when a trigger is in a node's list of solids, or
    ///   whatever ``clipMove(to:from:minimum:maximum:to:in:)`` throws.
    private func clipToLinks(node index: Int, _ clip: inout MoveClip, in store: EntityStore)
        throws(VirtualMachineError.Fault)
    {
        let node = areas.nodes[index]
        for touch in node.solids {
            guard let solid = store.solid(touch, fields), solid != .notSolid, touch != clip.passing else { continue }
            guard solid != .trigger else { throw .programError("Trigger in clipping list") }
            if clip.kind == .noMonsters && solid != .bsp { continue }
            guard clip.overlaps(store[touch, fields.absoluteMinimum], store[touch, fields.absoluteMaximum]) else {
                continue
            }
            if store[clip.passing, fields.size].x != 0 && store[touch, fields.size].x == 0 { continue }
            if clip.trace.allSolid { return }
            if store[touch, fields.owner] == clip.passing || store[clip.passing, fields.owner] == touch { continue }
            let isMonster = store.flags(touch, fields).contains(.monster)
            var trace = try clipMove(
                to: touch, from: clip.start, minimum: isMonster ? clip.monsterMinimum : clip.minimum,
                maximum: isMonster ? clip.monsterMaximum : clip.maximum, to: clip.end, in: store)
            if trace.allSolid || trace.startSolid || trace.fraction < clip.trace.fraction {
                trace.entity = touch
                trace.startSolid = trace.startSolid || clip.trace.startSolid
                clip.trace = trace
            } else if trace.startSolid {
                clip.trace.startSolid = true
            }
        }
        guard let axis = node.axis, let children = node.children else { return }
        if clip.boxMaximum[axis] > node.distance { try clipToLinks(node: children.above, &clip, in: store) }
        if clip.boxMinimum[axis] < node.distance { try clipToLinks(node: children.below, &clip, in: store) }
    }

    // MARK: Linking

    /// Files an entity by its bounds, and returns whether it went into an area node.
    ///
    /// This is the part of `SV_LinkEdict` (`world.c`) that files an entity: its absolute bounds, the world
    /// leaves it touches and its area node. The world and free entities are never linked. A non-solid
    /// entity is given bounds and leaves but isn't put in an area node. The entity is unlinked first, so
    /// calling this again after it moves replaces its old place.
    ///
    /// ```swift
    /// store[entity, fields.origin] = newOrigin
    /// world.link(entity, in: &store)
    /// ```
    ///
    /// - Parameters:
    ///   - entity: The entity to file.
    ///   - store: The entities, where the entity's absolute bounds are written.
    /// - Returns: `true` if the entity went into an area node; `false` for the world, a free entity or a
    ///   non-solid one.
    @discardableResult
    mutating func link(_ entity: EntityID, in store: inout EntityStore) -> Bool {
        unlink(entity)
        guard !entity.isWorld, !store.isFree(entity) else { return false }
        let origin = store[entity, fields.origin]
        var minimum = origin + store[entity, fields.minimum]
        var maximum = origin + store[entity, fields.maximum]
        // Items are easier to pick up, even off shelves, with bounds grown sideways.
        let growth: SIMD3<Float> = store.flags(entity, fields).contains(.item) ? SIMD3(15, 15, 0) : SIMD3(repeating: 1)
        minimum -= growth
        maximum += growth
        store[entity, fields.absoluteMinimum] = minimum
        store[entity, fields.absoluteMaximum] = maximum
        if store[entity, fields.modelIndex] != 0 {
            var leaves: [Int] = []
            findTouchedLeaves(map.world.pointHullRoot, minimum, maximum, into: &leaves)
            touchedLeaves[entity] = leaves
        } else {
            touchedLeaves[entity] = []
        }
        // C files any value but SOLID_NOT, and only SOLID_TRIGGER among the triggers.
        guard store[entity, fields.solid] != Float(SolidKind.notSolid.rawValue) else { return false }
        let isTrigger = store[entity, fields.solid] == Float(SolidKind.trigger.rawValue)
        areas.insert(entity, minimum: minimum, maximum: maximum, isTrigger: isTrigger)
        return true
    }

    /// Removes an entity from the area tree.
    ///
    /// The entity's recorded leaves are left as they were until it is linked again.
    ///
    /// - Parameter entity: The entity to remove. Nothing happens if it isn't linked.
    mutating func unlink(_ entity: EntityID) {
        areas.remove(entity)
    }

    /// Collects the non-solid world leaves that a box reaches, at most ``maximumLeavesPerEntity``.
    ///
    /// This is `SV_FindTouchedLeafs` (`world.c`). Each leaf is recorded by its number counted from 0, which
    /// is one less than its index in the map's leaves because leaf 0 is the solid outside.
    ///
    /// - Parameters:
    ///   - child: The node or leaf to start at, usually the world's root.
    ///   - minimum: The box's lowest corner, in world units.
    ///   - maximum: The box's highest corner, in world units.
    ///   - leaves: The leaf numbers found so far, which this call adds to.
    private func findTouchedLeaves(
        _ child: BSPChild, _ minimum: SIMD3<Float>, _ maximum: SIMD3<Float>, into leaves: inout [Int]
    ) {
        switch child {
        case .leaf(let index):
            guard map.leaves[index].contents != .solid, leaves.count < maximumLeavesPerEntity else { return }
            leaves.append(index - 1)
        case .node(let index):
            let node = map.nodes[index]
            let sides = Self.boxSides(minimum, maximum, of: map.planes[node.planeIndex])
            if sides & 1 != 0 { findTouchedLeaves(node.front, minimum, maximum, into: &leaves) }
            if sides & 2 != 0 { findTouchedLeaves(node.back, minimum, maximum, into: &leaves) }
        }
    }

    /// Returns which side of a plane a box is on: 1 in front, 2 behind, 3 across it.
    ///
    /// This is `BOX_ON_PLANE_SIDE` (`BoxOnPlaneSide` in `mathlib.c`). Bit 0 is set when any of the box is in
    /// front of the plane and bit 1 when any of it is behind.
    ///
    /// - Parameters:
    ///   - minimum: The box's lowest corner, in world units.
    ///   - maximum: The box's highest corner, in world units.
    ///   - plane: The plane to test against.
    /// - Returns: 1, 2 or 3 as described above.
    static func boxSides(_ minimum: SIMD3<Float>, _ maximum: SIMD3<Float>, of plane: BSPMap.Plane) -> Int {
        if let axis = plane.kind.axis {
            if plane.distance <= minimum[axis] { return 1 }
            return plane.distance >= maximum[axis] ? 2 : 3
        }
        let normal = plane.normal
        let near = SIMD3<Float>.zero.replacing(with: minimum, where: normal .< 0)
            .replacing(with: maximum, where: normal .>= 0)
        let far = SIMD3<Float>.zero.replacing(with: maximum, where: normal .< 0)
            .replacing(with: minimum, where: normal .>= 0)
        let nearDistance = normal.x * near.x + normal.y * near.y + normal.z * near.z
        let farDistance = normal.x * far.x + normal.y * far.y + normal.z * far.z
        return (nearDistance >= plane.distance ? 1 : 0) | (farDistance < plane.distance ? 2 : 0)
    }
}

/// One `SV_Move` in progress (`moveclip_t`).
///
/// `CollisionWorld/move(from:minimum:maximum:to:kind:passing:in:)` makes one, starting with the trace against
/// the world, and ``CollisionWorld/clipToLinks(node:_:in:)`` improves ``trace`` with each entity that hits
/// sooner. The inputs are fixed for the whole move; ``trace``, the monster box and the swept bounds are
/// filled in as it goes.
private struct MoveClip {
    /// The box's origin before the move, in world units.
    let start: SIMD3<Float>

    /// The box's origin after the move if nothing is in the way, in world units.
    let end: SIMD3<Float>

    /// The moving box's lowest corner, relative to its origin.
    let minimum: SIMD3<Float>

    /// The moving box's highest corner, relative to its origin.
    let maximum: SIMD3<Float>

    /// What the move collides with.
    let kind: MoveKind

    /// The moving entity, which is never hit.
    let passing: EntityID

    /// The nearest hit found so far.
    var trace: TraceResult

    /// The lowest corner of the box used against monsters: the same as ``minimum``, except for missiles.
    var monsterMinimum: SIMD3<Float>

    /// The highest corner of the box used against monsters: the same as ``maximum``, except for missiles.
    var monsterMaximum: SIMD3<Float>

    /// The lowest corner of the bounds the whole move sweeps, grown by one unit, in world units.
    var boxMinimum = SIMD3<Float>.zero

    /// The highest corner of the bounds the whole move sweeps, grown by one unit, in world units.
    var boxMaximum = SIMD3<Float>.zero

    /// Creates a move whose monster box is the same as its own box.
    ///
    /// - Parameters:
    ///   - start: The box's origin before the move.
    ///   - end: The box's origin after the move if nothing is in the way.
    ///   - minimum: The box's lowest corner, relative to its origin.
    ///   - maximum: The box's highest corner, relative to its origin.
    ///   - kind: What the move collides with.
    ///   - passing: The moving entity, which is never hit.
    ///   - trace: The trace against the world, which later hits replace if they are nearer.
    init(
        start: SIMD3<Float>, end: SIMD3<Float>, minimum: SIMD3<Float>, maximum: SIMD3<Float>, kind: MoveKind,
        passing: EntityID, trace: TraceResult
    ) {
        self.start = start
        self.end = end
        self.minimum = minimum
        self.maximum = maximum
        self.kind = kind
        self.passing = passing
        self.trace = trace
        monsterMinimum = minimum
        monsterMaximum = maximum
    }

    /// Returns `true` if a box overlaps the bounds the move sweeps; otherwise, `false`.
    ///
    /// - Parameters:
    ///   - minimum: The other box's lowest corner, in world units.
    ///   - maximum: The other box's highest corner, in world units.
    /// - Returns: Whether the boxes touch or overlap on all three axes.
    func overlaps(_ minimum: SIMD3<Float>, _ maximum: SIMD3<Float>) -> Bool {
        !any(boxMinimum .> maximum) && !any(boxMaximum .< minimum)
    }
}
