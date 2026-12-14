// SPDX-License-Identifier: GPL-2.0-or-later
// Models follow id Software's WinQuake r_main.c (R_DrawEntitiesOnList, R_DrawViewModel), r_alias.c
// (R_AliasSetupSkin, R_AliasSetupFrame, R_AliasPreparePoints: the seam fix on back-facing triangles) and
// r_sprite.c (R_DrawSprite, R_SetupAndDrawSprite).
import QuakeAssets
import QuakeClient
import QuakeSoftwareRenderer
import simd

extension FrameBuilder {
    /// Appends a draw for each alias model and sprite on the draw list, as WinQuake's `R_DrawEntitiesOnList` does.
    ///
    /// Entries whose model is missing or is a brush model are skipped; brush models are drawn by
    /// ``addBrushes()``.
    ///
    /// - Throws: ``MetalRendererError`` when the arena can't grow or a texture can't be made.
    mutating func addEntities() throws(MetalRendererError) {
        let models = frame.world.models
        for pose in entityList {
            guard models.indices.contains(pose.model), let model = models[pose.model] else { continue }
            switch model {
            case .alias(let alias): try addAlias(alias, pose: pose, isWeapon: false)
            case .sprite(let sprite): try addSprite(sprite, pose: pose)
            case .worldBrush, .brush: continue
            }
        }
    }

    /// Appends the view weapon's draw, following WinQuake's `R_DrawViewModel`.
    ///
    /// Nothing is added when the frame hides the weapon, there is none, its model isn't an alias model, or
    /// the horizontal field of view is wider than 90 degrees.
    ///
    /// - Throws: ``MetalRendererError`` when the arena can't grow or a texture can't be made.
    mutating func addViewWeapon() throws(MetalRendererError) {
        guard frame.drawsViewWeapon, let weapon = frame.viewWeapon, frame.camera.fieldOfView.x <= 90 else { return }
        let models = frame.world.models
        guard models.indices.contains(weapon.model), case .alias(let alias) = models[weapon.model] else { return }
        try addAlias(alias, pose: weapon, isWeapon: true)
    }

    /// Appends the draw of one alias model or of the view weapon.
    ///
    /// The model is lit from the light level at its origin and the dynamic lights. Its pose and skin are
    /// chosen for the frame's time; a frame or skin number that doesn't exist falls back to the first.
    ///
    /// - Parameters:
    ///   - model: The alias model.
    ///   - pose: The entity's origin, angles, frame, skin and colours.
    ///   - isWeapon: Whether this is the view weapon, which is lit as a view model and keeps its skin's colours.
    /// - Throws: ``MetalRendererError`` when the arena can't grow or the skin's texture can't be made.
    private mutating func addAlias(_ model: AliasModel, pose: EntityPose, isWeapon: Bool) throws(MetalRendererError) {
        let time = frame.hud.time
        let sampler = LightPointSampler(
            map: level.world.map, surfaces: level.world.geometry.surfaces, styleValues: frame.lightStyleValues,
            ambientLight: settings.ambientLight)
        let lighting = SoftwareRenderer.modelLighting(
            lightLevel: sampler.level(at: pose.origin), origin: pose.origin, lights: frame.lights, time: time,
            isViewModel: isWeapon)
        let shading = AliasVertexShading(lighting: lighting, angles: pose.angles)
        let frameIndex = model.frames.indices.contains(pose.frame) ? pose.frame : 0
        let posed = model.frames[frameIndex].poses.element(clientTime: time, syncBase: pose.syncBase)
        let vertices = Self.aliasVertices(model, pose: posed, shading: shading)
        let skinNumber = model.skins.indices.contains(pose.skin) ? pose.skin : 0
        let skins = model.skins[skinNumber]
        let element = skins.elementIndex(clientTime: time, syncBase: pose.syncBase)
        let texels = try level.picture(
            PictureKey(model: pose.model, group: skinNumber, element: element),
            pixels: skins.element(clientTime: time, syncBase: pose.syncBase))
        let object = isWeapon ? ObjectID(.viewWeapon, 0) : ObjectID(.aliasModel, pose.id)
        let uniforms = ModelUniforms(
            modelToClip: worldToClip * ClipSpace.aliasModelToWorld(origin: pose.origin, angles: pose.angles),
            skin: SIMD4(
                UInt32(model.skinWidth), UInt32(model.skinHeight), ModelSkinFlags.lit.rawValue,
                isWeapon ? 0 : playerColors(pose)),
            identity: SIMD4(object.rawValue, 0, 0, 0))
        plan.modelDraws.append(
            ModelDraw(
                kind: isWeapon ? .weapon : .alias, texels: texels, vertexOffset: try arena.append(vertices),
                vertexCount: vertices.count, uniformOffset: try arena.append(uniforms)))
    }

    /// Returns the triangles in the model's units, wound for Metal's front faces, with back-facing triangles
    /// reading the back half of the skin on seam vertices.
    ///
    /// Positions are the model's compressed vertex positions scaled and shifted by the model's own scale
    /// and origin. This follows WinQuake's `R_AliasPreparePoints` seam fix: a vertex on the skin's seam
    /// moves right by half the skin's width when its triangle faces away.
    ///
    /// - Parameters:
    ///   - model: The alias model, for its triangles, texture coordinates, scale and origin.
    ///   - pose: The frame's vertices to use.
    ///   - shading: The light that each vertex's normal receives.
    /// - Returns: Three vertices for each triangle, in the order Metal draws them.
    static func aliasVertices(_ model: AliasModel, pose: AliasModel.Pose, shading: AliasVertexShading)
        -> [ModelVertex]
    {
        let lights = pose.vertices.map { Float(shading.light(normalIndex: $0.normalIndex)) }
        let positions = pose.vertices.map { model.scale * SIMD3<Float>($0.position) + model.origin }
        let seamAdjust = Float(model.skinWidth >> 1)
        var vertices: [ModelVertex] = []
        vertices.reserveCapacity(model.triangles.count * 3)
        for triangle in model.triangles {
            let corners = triangle.vertexIndices
            for index in [corners.z, corners.y, corners.x] {
                let coordinate = model.textureCoordinates[index]
                var s = Float(coordinate.s)
                if !triangle.facesFront, coordinate.isOnSeam { s += seamAdjust }
                vertices.append(
                    ModelVertex(
                        position: SIMD4(positions[index], 1), skin: SIMD2(s, Float(coordinate.t)), light: lights[index])
                )
            }
        }
        return vertices
    }

    /// Returns the colours of the player an entity shows, plus one, or 0 for an entity that isn't a player.
    ///
    /// - Parameter pose: The entity, whose `colormap` names a scoreboard slot (counted from 1) or is 0.
    /// - Returns: The shirt and trouser colours of that slot plus 1, or 0 when `pose` names no slot.
    private func playerColors(_ pose: EntityPose) -> UInt32 {
        let scores = frame.hud.scores
        guard pose.colormap > 0, pose.colormap <= scores.count else { return 0 }
        return UInt32(truncatingIfNeeded: scores[pose.colormap - 1].colors + 1)
    }

    /// Appends the draw of one sprite, as a rectangle of two triangles.
    ///
    /// The sprite is placed with WinQuake's `R_SetupAndDrawSprite` axes. It isn't drawn when it faces
    /// away from the camera.
    ///
    /// - Parameters:
    ///   - sprite: The sprite model.
    ///   - pose: The entity's origin, frame and orientation.
    /// - Throws: ``MetalRendererError`` when the arena can't grow or the frame's texture can't be made.
    private mutating func addSprite(_ sprite: SpriteModel, pose: EntityPose) throws(MetalRendererError) {
        let time = frame.hud.time
        let frameNumber = sprite.frames.indices.contains(pose.frame) ? pose.frame : 0
        let frames = sprite.frames[frameNumber]
        let image = frames.element(clientTime: time, syncBase: pose.syncBase)
        guard var axes = SoftwareRenderer.spriteAxes(sprite.orientation, entity: pose, view: view.orientation)
        else { return }
        axes.origin = pose.origin
        if sprite.beamLength != 0 { axes.origin += axes.forward * -sprite.beamLength }
        guard dot(axes.forward, frame.camera.origin - axes.origin) < 0 else { return }
        let width = Float(image.image.width)
        let height = Float(image.image.height)
        let top = axes.up * Float(image.origin.y)
        let bottom = axes.up * Float(image.origin.y - image.image.height)
        let left = axes.right * Float(image.origin.x)
        let right = axes.right * Float(image.image.width + image.origin.x)
        let corners = [
            ModelVertex(position: SIMD4(axes.origin + top + left, 1), skin: SIMD2(0, 0), light: 0),
            ModelVertex(position: SIMD4(axes.origin + top + right, 1), skin: SIMD2(width, 0), light: 0),
            ModelVertex(position: SIMD4(axes.origin + bottom + right, 1), skin: SIMD2(width, height), light: 0),
            ModelVertex(position: SIMD4(axes.origin + bottom + left, 1), skin: SIMD2(0, height), light: 0),
        ]
        let vertices = [corners[0], corners[1], corners[2], corners[0], corners[2], corners[3]]
        let element = frames.elementIndex(clientTime: time, syncBase: pose.syncBase)
        let texels = try level.picture(
            PictureKey(model: pose.model, group: frameNumber, element: element), pixels: image.image.pixels)
        let uniforms = ModelUniforms(
            modelToClip: worldToClip,
            skin: SIMD4(UInt32(image.image.width), UInt32(image.image.height), ModelSkinFlags.masked.rawValue, 0),
            identity: SIMD4(ObjectID(.sprite, pose.id).rawValue, 0, 0, 0))
        plan.modelDraws.append(
            ModelDraw(
                kind: .sprite, texels: texels, vertexOffset: try arena.append(vertices), vertexCount: vertices.count,
                uniformOffset: try arena.append(uniforms)))
    }
}
