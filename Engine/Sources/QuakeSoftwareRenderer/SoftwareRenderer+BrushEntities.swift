// SPDX-License-Identifier: GPL-2.0-or-later
// Brush entities follow id Software's WinQuake r_main.c (R_DrawBEntitiesOnList, R_BmodelCheckBBox),
// r_efrag.c (R_SplitEntityOnNode2), mathlib.c (BOX_ON_PLANE_SIDE) and r_bsp.c
// (R_DrawSubmodelPolygons, R_DrawSolidClippedSubmodelPolygons).
import QuakeAssets
import QuakeClient
import QuakeFoundation

/// A brush entity's model as the edge renderer sees it.
struct BrushEntityModel {
    let brush: Int
    let map: BSPMap
    let faces: Range<Int>
    let bounds: BSPBounds
    let radius: Float
    /// The model's own node tree, for dynamic lights; nil for a separate .bsp file.
    let lightRoot: BSPChild?
}

extension SoftwareRenderer {
    /// The model of a draw-list entry, if it is a brush model.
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

    /// R_DrawBEntitiesOnList: emits the faces of every brush entity on the draw list.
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

    /// R_BmodelCheckBBox: the frustum planes a brush entity straddles, or nil when it is wholly outside one.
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

    /// R_SplitEntityOnNode2: the first visible node the box straddles, or the one leaf that holds it.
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

    static let inFront = 1
    static let behind = 2

    /// BOX_ON_PLANE_SIDE: 1 if the box is in front of the plane, 2 if behind, 3 if it crosses it.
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

    /// Whether a brush face points at the camera, by more than the backface epsilon.
    func facesCamera(_ surface: BrushSurface, map: BSPMap) -> Bool {
        let plane = map.planes[surface.planeIndex]
        let distance = Double(CMath.dot(view.modelOrigin, plane.normal) - plane.distance)
        return surface.flags.contains(.planeBack)
            ? distance < -Self.backfaceEpsilon : distance > Self.backfaceEpsilon
    }

    /// R_DrawSubmodelPolygons: a brush entity inside one leaf; its faces take that leaf's key.
    private func drawSubmodelFaces(_ model: BrushEntityModel, leafKey: Int32, clipFlags: UInt8) {
        guard let tables = world?.brushes[model.brush].tables else { return }
        for face in model.faces where facesCamera(tables.surfaces[face], map: model.map) {
            currentKey = leafKey
            renderFace(FaceReference(brush: model.brush, surface: face), clipFlags: clipFlags)
        }
    }
}
