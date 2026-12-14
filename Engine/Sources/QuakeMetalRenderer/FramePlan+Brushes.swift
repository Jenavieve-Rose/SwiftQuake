// SPDX-License-Identifier: GPL-2.0-or-later
// Brush drawing follows id Software's WinQuake r_main.c (R_DrawBEntitiesOnList, R_BmodelCheckBBox),
// r_light.c (R_PushDlights, R_MarkLights) and r_surf.c (R_TextureAnimation).
import QuakeAssets
import QuakeClient
import QuakeSoftwareRenderer
import simd

/// A brush entity that survived culling: which model it draws and where.
///
/// A brush entity is a door, lift, button or other moving part of the level, or a pick-up that has its own
/// `.bsp` model. ``FrameBuilder/addBrushes()`` makes one for each entry of the draw list that passes
/// the frustum and PVS tests, then draws it after the world.
///
/// ```swift
/// let entities = entityList.compactMap(brushEntity(of:))
/// for entity in entities {
///     let faces = FaceVisibility.entityFaces(entity.faces, of: entity.brush.map, eye: eye)
/// }
/// ```
struct BrushEntity {
    /// The GPU resources of the map the entity's model comes from.
    let brush: GPUBrush

    /// The indices of the model's faces in the map's face array.
    let faces: Range<Int>

    /// The entity's origin, angles and animation state for the frame.
    let pose: EntityPose

    /// The transform that places the model's own space in the world.
    let modelToWorld: simd_float4x4

    /// The model's own node tree, for dynamic lights; nil for a separate `.bsp` model.
    let lightRoot: BSPChild?

    /// What the object ID of the model's pixels says they belong to.
    ///
    /// A submodel of the world map reports ``ObjectID/Kind/worldFace``; a model loaded from its own file
    /// reports ``ObjectID/Kind/modelFace``.
    let kind: ObjectID.Kind
}

extension FrameBuilder {
    /// Appends the world's brush draw, then one for each brush entity on the draw list.
    ///
    /// Dynamic lights are marked on the world's faces first. A submodel of the world map also marks them from
    /// its own head node, so that its faces are lit too. Entities are skipped if ``RendererSettings`` doesn't
    /// draw them. The world follows WinQuake's `R_RenderView_` and the entities follow
    /// `R_DrawBEntitiesOnList`.
    ///
    /// - Throws: ``MetalRendererError`` when the arena can't grow to hold the records.
    mutating func addBrushes() throws(MetalRendererError) {
        let worldMap = level.world.map
        let entities = settings.drawsEntities ? entityList.compactMap(brushEntity(of:)) : []
        var marks = DynamicLightMarks(faceCount: worldMap.faces.count)
        let lights = Array(frame.lights)
        marks.mark(lights, from: .node(0), in: worldMap)
        for entity in entities {
            if let root = entity.lightRoot { marks.mark(lights, from: root, in: worldMap) }
        }
        let worldFaces = FaceVisibility.worldFaces(of: worldMap, visible: frame.potentiallyVisibleSet, view: view)
        try addBrushDraw(
            level.world, faces: worldFaces, range: worldMap.world.faceRange, modelToWorld: matrix_identity_float4x4,
            entityFrame: 0, kind: .worldFace, marks: marks)
        for entity in entities {
            let eye = ClipSpace.modelPoint(ofWorld: frame.camera.origin, modelToWorld: entity.modelToWorld)
            let faces = FaceVisibility.entityFaces(entity.faces, of: entity.brush.map, eye: eye)
            try addBrushDraw(
                entity.brush, faces: faces, range: entity.faces, modelToWorld: entity.modelToWorld,
                entityFrame: entity.pose.frame, kind: entity.kind, marks: entity.kind == .worldFace ? marks : nil)
        }
    }

    /// Returns the brush model a draw-list entry draws, if it is one that the frustum and the PVS let through.
    ///
    /// - Parameter pose: The entity's pose from the draw list.
    /// - Returns: The entity ready to draw, or `nil` when its model isn't a brush model, isn't loaded, or is
    ///   culled.
    private func brushEntity(of pose: EntityPose) -> BrushEntity? {
        let models = frame.world.models
        guard models.indices.contains(pose.model), let model = models[pose.model],
            let index = level.brushForModel[pose.model]
        else { return nil }
        let brush = level.brushes[index]
        let faces: Range<Int>
        let bounds: BSPBounds
        var lightRoot: BSPChild?
        switch model {
        case .worldBrush(let submodel):
            let info = brush.map.submodels[submodel]
            (faces, bounds) = (info.faceRange, info.cullingBounds)
            if info.faceRange.lowerBound != 0 { lightRoot = info.pointHullRoot }
        case .brush(let map):
            (faces, bounds) = (map.world.faceRange, map.world.cullingBounds)
        case .alias, .sprite:
            return nil
        }
        guard isVisible(pose: pose, bounds: bounds) else { return nil }
        return BrushEntity(
            brush: brush, faces: faces, pose: pose,
            modelToWorld: ClipSpace.brushModelToWorld(origin: pose.origin, angles: pose.angles),
            lightRoot: lightRoot, kind: index == 0 ? .worldFace : .modelFace)
    }

    /// Returns `true` if a brush entity may be seen; otherwise, `false`.
    ///
    /// This follows WinQuake's `R_BmodelCheckBBox`: a rotated entity is tested as a sphere around its
    /// origin and an unrotated one as its box. The entity must also touch a leaf in the potentially
    /// visible set.
    ///
    /// - Parameters:
    ///   - pose: The entity's origin and angles.
    ///   - bounds: The model's culling box in its own space.
    /// - Returns: Whether to draw the entity.
    private func isVisible(pose: EntityPose, bounds: BSPBounds) -> Bool {
        let placed = BSPBounds(minimum: pose.origin + bounds.minimum, maximum: pose.origin + bounds.maximum)
        if pose.angles != .zero {
            let radius = BrushSurfaces.radius(of: bounds)
            for index in 0..<4 {
                let plane = view.orientation.clipPlanes[index]
                if dot(pose.origin, plane.normal) - plane.distance <= -radius { return false }
            }
        } else if !view.mayShow(placed) {
            return false
        }
        return level.world.map.leaves(touching: placed).contains(where: frame.potentiallyVisibleSet.contains(leaf:))
    }

    /// Uploads one brush draw: the faces' triangles, a ``FaceFrame`` for every face of the model, the transform.
    ///
    /// A face that is lit gets a mip level chosen from its distance; sky and turbulent faces stay at 0.
    /// The face's texture is the animated one for the frame's time and the entity's frame. Nothing is
    /// added if no faces remain.
    ///
    /// - Parameters:
    ///   - brush: The model's GPU resources.
    ///   - faces: The indices of the faces to draw.
    ///   - range: The indices of all the model's faces; one ``FaceFrame`` is written for each, in order.
    ///   - modelToWorld: The transform from the model's space to the world; the identity for the world.
    ///   - entityFrame: The entity's animation frame, which picks a texture's alternate set.
    ///   - kind: The kind that the draw's object IDs report.
    ///   - marks: The dynamic lights marked on the world's faces, or `nil` for a model whose faces take none.
    /// - Throws: ``MetalRendererError`` when the arena can't grow to hold the records.
    private mutating func addBrushDraw(
        _ brush: GPUBrush, faces: [Int], range: Range<Int>, modelToWorld: simd_float4x4, entityFrame: Int,
        kind: ObjectID.Kind, marks: DynamicLightMarks?
    ) throws(MetalRendererError) {
        guard !faces.isEmpty else { return }
        let geometry = brush.geometry
        var indices: [UInt32] = []
        indices.reserveCapacity(faces.reduce(0) { $0 + geometry.faceIndexRanges[$1].count })
        var states = [FaceFrame](
            repeating: FaceFrame(texture: 0, mipLevel: 0, lightBits: 0), count: range.count)
        for face in faces {
            indices.append(contentsOf: geometry.indices[geometry.faceIndexRanges[face]])
            let surface = geometry.surfaces.surfaces[face]
            let isLit = geometry.faces[face].lighting.z == FaceKind.lit.rawValue
            let mip =
                isLit
                ? FaceVisibility.mipLevel(
                    of: face, in: geometry, modelToWorld: modelToWorld == matrix_identity_float4x4 ? nil : modelToWorld,
                    view: view) : 0
            let texture = geometry.surfaces.animatedTexture(
                surface.textureIndex, time: frame.hud.time, entityFrame: entityFrame)
            states[face - range.lowerBound] = FaceFrame(
                texture: UInt32(texture), mipLevel: UInt32(mip), lightBits: marks?.bits[face] ?? 0)
        }
        guard !indices.isEmpty else { return }
        let draw = DrawUniforms(
            modelToClip: worldToClip * modelToWorld,
            identity: SIMD4(ObjectID(kind, 0).rawValue, UInt32(range.lowerBound), 0, 0))
        plan.brushDraws.append(
            BrushDraw(
                brush: brush, indexOffset: try arena.append(indices), indexCount: indices.count,
                frameOffset: try arena.append(states), drawOffset: try arena.append(draw)))
    }
}
