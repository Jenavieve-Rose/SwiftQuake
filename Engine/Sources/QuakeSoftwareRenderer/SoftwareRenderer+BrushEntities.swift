// SPDX-License-Identifier: GPL-2.0-or-later
// Brush entities follow id Software's WinQuake r_main.c (R_DrawBEntitiesOnList, R_BmodelCheckBBox),
// r_efrag.c (R_SplitEntityOnNode2), mathlib.c (BOX_ON_PLANE_SIDE) and r_bsp.c
// (R_DrawSubmodelPolygons, R_DrawSolidClippedSubmodelPolygons).
import QuakeAssets
import QuakeClient
import QuakeFoundation

/// A brush entity's model as the edge renderer sees it.
///
/// ``SoftwareRenderer/brushEntityModel(of:)`` makes one for each brush entity on the draw list, each frame.
/// It gathers what drawing needs from the entity's map: which prepared brush holds its faces, which of
/// that map's faces are the entity's, and its bounds for culling and for finding the world node to start
/// from.
///
/// ```swift
/// guard let model = brushEntityModel(of: pose) else { continue }
/// let bounds = BSPBounds(
///     minimum: pose.origin + model.bounds.minimum, maximum: pose.origin + model.bounds.maximum)
/// ```
struct BrushEntityModel {
    /// The index of the model's prepared brush in the renderer's world, which holds its surface tables.
    let brush: Int

    /// The map the model's faces, edges and vertices are read from.
    let map: BSPMap

    /// The range of indices in the map's faces that belong to the model.
    let faces: Range<Int>

    /// The model's bounds around its own origin, as WinQuake culls them, in world units.
    let bounds: BSPBounds

    /// The distance from the model's origin to the furthest corner of ``bounds``, in world units.
    let radius: Float

    /// The root of the model's own node tree, which dynamic lights are marked down.
    ///
    /// It is `nil` for a model that has no tree of its own to mark: the world itself, and a model loaded
    /// from a separate `.bsp` file.
    let lightRoot: BSPChild?
}

extension SoftwareRenderer {
    /// Returns the brush model of a draw-list entry, if it has one.
    ///
    /// ```swift
    /// guard let model = brushEntityModel(of: pose) else { continue }
    /// ```
    ///
    /// - Parameter pose: The entity's pose; its `model` indexes the frame's model list.
    /// - Returns: The model's faces and bounds, or `nil` when the entity has no model, or its model is an
    ///   alias model or a sprite.
    func brushEntityModel(of pose: EntityPose) -> BrushEntityModel? {
        guard let prepared = world, models.indices.contains(pose.model), let model = models[pose.model],
            let brush = prepared.brushForModel[pose.model]
        else { return nil }
        let map = prepared.brushes[brush].map
        switch model {
        case .worldBrush(let submodel):
            let info = map.submodels[submodel]
            return BrushEntityModel(
                brush: brush, map: map, faces: info.faceRange, bounds: info.cullingBounds,
                radius: BrushSurfaces.radius(of: info.cullingBounds),
                lightRoot: info.faceRange.lowerBound != 0 ? info.pointHullRoot : nil)
        case .brush:
            let info = map.world
            return BrushEntityModel(
                brush: brush, map: map, faces: info.faceRange, bounds: info.cullingBounds,
                radius: BrushSurfaces.radius(of: info.cullingBounds), lightRoot: nil)
        case .alias, .sprite:
            return nil
        }
    }

    /// Emits the faces of every brush entity on the draw list.
    ///
    /// This is WinQuake's `R_DrawBEntitiesOnList`. Each entity that survives the frustum test has its frame
    /// of reference moved to its own origin and angles, then is drawn whole into one leaf or cut along the
    /// world's planes, depending on how many leaves its bounds touch. Entity 0, the world, is skipped.
    func drawBrushEntities() {
        guard settings.drawsEntities else { return }
        isInSubmodel = true
        for index in entities.indices.dropFirst() {
            let pose = entities[index]
            guard let model = brushEntityModel(of: pose) else { continue }
            let bounds = BSPBounds(
                minimum: pose.origin + model.bounds.minimum, maximum: pose.origin + model.bounds.maximum)
            guard let clipFlags = brushClipFlags(pose: pose, radius: model.radius, bounds: bounds) else { continue }
            currentEntity = index
            view.modelOrigin = view.origin - pose.origin
            view.rotate(by: pose.angles, screenEdges: projection.screenEdges)
            if let root = model.lightRoot { markLights(from: root) }
            if let top = world.flatMap({ topNode(for: bounds, in: $0.map, from: .node(0)) }) {
                switch top {
                case .node:
                    drawClippedSubmodelFaces(model, pose: pose, topNode: top, clipFlags: clipFlags)
                case .leaf(let leaf):
                    drawSubmodelFaces(model, leafKey: world?.leafKey[leaf] ?? 0, clipFlags: clipFlags)
                }
            }
            view.restoreBase(screenEdges: projection.screenEdges)
        }
        isInSubmodel = false
    }

    /// Returns the frustum planes a brush entity straddles, or `nil` when it is wholly outside one.
    ///
    /// This is WinQuake's `R_BmodelCheckBBox`. A rotated entity is tested as a sphere of `radius` around its
    /// origin; any other entity is tested as the box `bounds`.
    ///
    /// - Parameters:
    ///   - pose: The entity's pose; its `origin` and whether its `angles` are zero choose the test.
    ///   - radius: The bounding sphere's radius, in world units.
    ///   - bounds: The entity's bounding box in world units, with its origin already added.
    /// - Returns: The planes the entity crosses, one bit per frustum plane (bit `n` for plane `n`), or `nil`
    ///   when it is entirely outside one of them.
    private func brushClipFlags(pose: EntityPose, radius: Float, bounds: BSPBounds) -> UInt8? {
        var flags: UInt8 = 0
        if pose.angles != .zero {
            for plane in 0..<4 {
                let clip = view.clipPlanes[plane]
                let distance = Double(CMath.dot(pose.origin, clip.normal)) - Double(clip.distance)
                if distance <= -Double(radius) { return nil }
                if distance <= Double(radius) { flags |= 1 << plane }
            }
            return flags
        }
        let corners: [6 of Float] = [
            bounds.minimum.x, bounds.minimum.y, bounds.minimum.z, bounds.maximum.x, bounds.maximum.y,
            bounds.maximum.z,
        ]
        for plane in 0..<4 {
            let indexes = view.frustumIndexes[plane]
            let clip = view.clipPlanes[plane]
            let reject = SIMD3(corners[indexes[0]], corners[indexes[1]], corners[indexes[2]])
            if Double(CMath.dot(reject, clip.normal)) - Double(clip.distance) <= 0 { return nil }
            let accept = SIMD3(corners[indexes[3]], corners[indexes[4]], corners[indexes[5]])
            if Double(CMath.dot(accept, clip.normal)) - Double(clip.distance) <= 0 { flags |= 1 << plane }
        }
        return flags
    }

    /// Returns the first visible node a box straddles, or the one leaf that holds it.
    ///
    /// This is WinQuake's `R_SplitEntityOnNode2`. It walks down from `child` into whichever side the box is
    /// wholly on, and stops at the node whose plane the box crosses.
    ///
    /// - Parameters:
    ///   - box: The entity's bounding box in world units.
    ///   - map: The world map whose nodes are walked.
    ///   - child: The node or leaf to start from; the world's first node for a whole search.
    /// - Returns: A node or leaf, or `nil` when the walk meets a node or leaf that wasn't visible this frame,
    ///   or a solid leaf.
    private func topNode(for box: BSPBounds, in map: BSPMap, from child: BSPChild) -> BSPChild? {
        switch child {
        case .leaf(let index):
            guard world?.leafVisibleFrame[index] == visibleFrameCount else { return nil }
            return map.leaves[index].contents != .solid ? child : nil
        case .node(let index):
            guard world?.nodeVisibleFrame[index] == visibleFrameCount else { return nil }
            let node = map.nodes[index]
            let sides = Self.boxSides(box, plane: map.planes[node.planeIndex])
            if sides == (Self.inFront | Self.behind) { return child }
            return topNode(for: box, in: map, from: sides & Self.inFront != 0 ? node.front : node.back)
        }
    }

    /// The bit ``boxSides(_:plane:)`` sets when part of the box is in front of the plane.
    static let inFront = 1

    /// The bit ``boxSides(_:plane:)`` sets when part of the box is behind the plane.
    static let behind = 2

    /// Returns which sides of a plane a box is on.
    ///
    /// This is WinQuake's `BOX_ON_PLANE_SIDE`. A plane facing along an axis is tested against the box's
    /// bounds on that axis; any other plane is tested with the two corners of the box that are furthest and
    /// nearest along its normal.
    ///
    /// - Parameters:
    ///   - box: The box, in the same space as the plane.
    ///   - plane: The plane to test against.
    /// - Returns: ``inFront`` (1) if the box is wholly in front, ``behind`` (2) if wholly behind, or both
    ///   (3) if the plane crosses it.
    static func boxSides(_ box: BSPBounds, plane: BSPMap.Plane) -> Int {
        if let axis = plane.kind.axis {
            if plane.distance <= box.minimum[axis] { return inFront }
            if plane.distance >= box.maximum[axis] { return behind }
            return inFront | behind
        }
        var farthest = SIMD3<Float>.zero
        var nearest = SIMD3<Float>.zero
        for axis in 0..<3 {
            let isNegative = plane.normal[axis] < 0
            farthest[axis] = isNegative ? box.minimum[axis] : box.maximum[axis]
            nearest[axis] = isNegative ? box.maximum[axis] : box.minimum[axis]
        }
        var sides = 0
        if CMath.dot(plane.normal, farthest) >= plane.distance { sides = inFront }
        if CMath.dot(plane.normal, nearest) < plane.distance { sides |= behind }
        return sides
    }

    /// Returns `true` if a brush face points at the camera by more than ``backfaceEpsilon``; otherwise,
    /// `false`.
    ///
    /// The distance is measured from the camera's position in the entity's frame (`view.modelOrigin`), and a
    /// face whose plane faces backwards has its sign flipped.
    ///
    /// - Parameters:
    ///   - surface: The face to test.
    ///   - map: The map that holds the face's plane.
    /// - Returns: Whether the face is turned towards the camera.
    func facesCamera(_ surface: BrushSurface, map: BSPMap) -> Bool {
        let plane = map.planes[surface.planeIndex]
        let distance = Double(CMath.dot(view.modelOrigin, plane.normal) - plane.distance)
        return surface.flags.contains(.planeBack)
            ? distance < -Self.backfaceEpsilon : distance > Self.backfaceEpsilon
    }

    /// Draws every camera-facing face of a brush entity that sits inside one leaf.
    ///
    /// This is WinQuake's `R_DrawSubmodelPolygons`. Each face takes the leaf's key, which orders it against
    /// the world's surfaces.
    ///
    /// - Parameters:
    ///   - model: The brush entity's model, with the range of faces to draw.
    ///   - leafKey: The sort key of the leaf that holds the entity.
    ///   - clipFlags: The frustum planes the entity straddles, one bit per plane.
    private func drawSubmodelFaces(_ model: BrushEntityModel, leafKey: Int32, clipFlags: UInt8) {
        guard let tables = world?.brushes[model.brush].tables else { return }
        for face in model.faces where facesCamera(tables.surfaces[face], map: model.map) {
            currentKey = leafKey
            renderFace(FaceReference(brush: model.brush, surface: face), clipFlags: clipFlags)
        }
    }
}
