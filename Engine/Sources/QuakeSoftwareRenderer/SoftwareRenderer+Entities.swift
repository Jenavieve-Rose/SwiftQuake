// SPDX-License-Identifier: GPL-2.0-or-later
// Entity drawing follows id Software's WinQuake r_main.c (R_DrawEntitiesOnList, R_DrawViewModel) and
// cl_parse.c (CL_NewTranslation, the player colour ranges).
import QuakeAssets
import QuakeClient
import QuakeFoundation

extension SoftwareRenderer {
    /// The first palette entry of the 16 that a player's shirt colour replaces (`TOP_RANGE`).
    static let shirtRange = 16

    /// The first palette entry of the 16 that a player's trouser colour replaces (`BOTTOM_RANGE`).
    static let pantsRange = 96

    /// Draws the alias models and sprites, skipping the alias models whose bounding box is off screen
    /// (`R_DrawEntitiesOnList`).
    func drawEntities() {
        guard settings.drawsEntities else { return }
        for index in entities.indices.dropFirst() {
            let entity = entities[index]
            guard models.indices.contains(entity.model), let model = models[entity.model] else { continue }
            switch model {
            case .sprite(let sprite):
                drawSprite(sprite, pose: entity)
            case .alias(let alias):
                guard let acceptance = aliasAcceptance(alias, pose: entity) else { continue }
                let lighting = Self.modelLighting(
                    lightLevel: lightLevel(at: entity.origin), origin: entity.origin, lights: lights, time: time,
                    isViewModel: false)
                drawAliasModel(alias, pose: entity, lighting: lighting, acceptance: acceptance, isViewModel: false)
            case .worldBrush, .brush:
                continue
            }
        }
        drawRecordedRows()
    }

    /// Draws the model rows and points and the sprite spans recorded since the last call, each band of rows
    /// on its own core, in the order they were made.
    ///
    /// Called before anything else draws over them.
    func drawRecordedRows() {
        guard !bandDraws.isEmpty else { return }
        do {
            let draws = bandDraws
            framebuffer.withBands(draws.bands) { index, band in draws.draw(band: index, into: band) }
        }
        bandDraws.removeAll()
    }

    /// Draws the weapon the player holds.
    ///
    /// This is WinQuake's `R_DrawViewModel`. The weapon is lit at least a little and is always drawn through
    /// the clipping path. Nothing is drawn when the settings turn the view model off, or when the field of
    /// view is wider than 90 degrees.
    ///
    /// ```swift
    /// drawViewModel(weapon, fieldOfView: frame.camera.fieldOfView.x)
    /// ```
    ///
    /// - Parameters:
    ///   - weapon: The weapon's pose; its `model` must be an alias model.
    ///   - fieldOfView: The camera's horizontal field of view, in degrees.
    func drawViewModel(_ weapon: EntityPose, fieldOfView: Float) {
        guard settings.drawsViewModel, fieldOfView <= 90 else { return }
        guard models.indices.contains(weapon.model), case .alias(let alias) = models[weapon.model] else { return }
        let lighting = Self.modelLighting(
            lightLevel: lightLevel(at: weapon.origin), origin: weapon.origin, lights: lights, time: time,
            isViewModel: true)
        drawAliasModel(alias, pose: weapon, lighting: lighting, acceptance: [], isViewModel: true)
        drawRecordedRows()
    }

    /// Returns the lighting `R_DrawEntitiesOnList` and `R_DrawViewModel` give a model.
    ///
    /// The ambient light is the light below the model, at least 24 for the weapon, plus every live dynamic
    /// light within reach. The result is capped so models don't overbrighten: the ambient light at 128, and
    /// the ambient and shade together at 192.
    ///
    /// ```swift
    /// let lighting = SoftwareRenderer.modelLighting(
    ///     lightLevel: lightLevel(at: entity.origin), origin: entity.origin, lights: lights, time: time,
    ///     isViewModel: false)
    /// ```
    ///
    /// - Parameters:
    ///   - lightLevel: The light of the lightmap below the model, from 0 to 255.
    ///   - origin: The model's position in world units.
    ///   - lights: The frame's dynamic lights.
    ///   - time: The client time in seconds; a light whose `dieTime` has passed is ignored.
    ///   - isViewModel: Whether the model is the weapon, which gets a minimum of light and ignores lights of
    ///     radius 0.
    /// - Returns: The ambient light and the shade to apply.
    package static func modelLighting(
        lightLevel: Int, origin: SIMD3<Float>, lights: [DynamicLight], time: Double, isViewModel: Bool
    ) -> AliasLighting {
        let level = Int32(lightLevel)
        var lighting = AliasLighting(ambient: isViewModel ? max(level, 24) : level, shade: 0)
        lighting.shade = lighting.ambient
        for light in lights where Double(light.dieTime) >= time && (!isViewModel || light.radius != 0) {
            let add = light.radius - CMath.length(origin - light.origin)
            if add > 0 { lighting.ambient = Int32(saturating: Float(lighting.ambient) + add) }
        }
        return clampedModelLight(lighting)
    }

    /// Returns lighting capped so models don't overbrighten.
    ///
    /// The ambient light is held to 128, and the ambient light plus the shade to 192, by reducing the shade.
    ///
    /// - Parameter lighting: The lighting before the cap.
    /// - Returns: The lighting with the caps applied.
    private static func clampedModelLight(_ lighting: AliasLighting) -> AliasLighting {
        var result = lighting
        if result.ambient > 128 { result.ambient = 128 }
        if result.ambient + result.shade > 192 { result.shade = 192 - result.ambient }
        return result
    }

    /// Returns the colormap an entity's skin is shaded through.
    ///
    /// That is the standard colormap, or the translation of it for the colours of the player the entity
    /// wears. Translations are made on first use and kept by colour value in the renderer.
    ///
    /// - Parameters:
    ///   - entity: The entity's pose; a `colormap` from 1 up names a player, by number plus one.
    ///   - isViewModel: Whether the entity is the weapon, which always uses the standard colormap.
    /// - Returns: A colormap in rows of 256 palette indices, one row for each light level.
    func colormap(forEntity entity: EntityPose, isViewModel: Bool) -> [UInt8] {
        guard !isViewModel, entity.colormap > 0, entity.colormap <= scores.count else { return colormap }
        let colors = scores[entity.colormap - 1].colors
        if let cached = translations[colors] { return cached }
        let translated = Self.translation(of: colormap, colors: colors)
        translations[colors] = translated
        return translated
    }

    /// Returns a colormap with the shirt and pants ranges of every light row replaced by a player's colours.
    ///
    /// This is WinQuake's `CL_NewTranslation`. Ranges that start at 128 or above run backwards in the
    /// palette, so they are copied reversed.
    ///
    /// ```swift
    /// let translated = SoftwareRenderer.translation(of: colormap, colors: scores[number].colors)
    /// ```
    ///
    /// - Parameters:
    ///   - colormap: The standard colormap, in rows of 256 palette indices.
    ///   - colors: The player's colours: the shirt in the high four bits and the pants in the low four.
    /// - Returns: A copy of `colormap` with the two ranges replaced.
    package static func translation(of colormap: [UInt8], colors: Int) -> [UInt8] {
        var table = colormap
        let shirt = colors & 0xF0
        let pants = (colors & 15) << 4
        for row in stride(from: 0, to: min(colormap.count, Colormap.lightLevelCount * 256), by: 256) {
            for offset in 0..<16 {
                table[row + shirtRange + offset] = colormap[row + (shirt < 128 ? shirt + offset : shirt + 15 - offset)]
                table[row + pantsRange + offset] = colormap[row + (pants < 128 ? pants + offset : pants + 15 - offset)]
            }
        }
        return table
    }
}
