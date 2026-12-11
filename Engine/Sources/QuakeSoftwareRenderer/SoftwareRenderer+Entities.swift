// SPDX-License-Identifier: GPL-2.0-or-later
// Entity drawing follows id Software's WinQuake r_main.c (R_DrawEntitiesOnList, R_DrawViewModel) and
// cl_parse.c (CL_NewTranslation, the player colour ranges).
import QuakeAssets
import QuakeClient
import QuakeFoundation

extension SoftwareRenderer {
    /// `MAX_SCOREBOARD` player colour slots an entity's colormap number can name.
    static let playerSlotCount = 16
    /// The palette rows a player's shirt and pants colours replace (`TOP_RANGE`, `BOTTOM_RANGE`).
    static let shirtRange = 16
    static let pantsRange = 96

    /// R_DrawEntitiesOnList: alias models and sprites, skipping what the bounding box rejects.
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

    /// Draws the model rows and points and the sprite spans recorded since the last call, each band of rows on
    /// its own core, in the order they were made. Called before anything else draws over them.
    func drawRecordedRows() {
        guard !bandDraws.isEmpty else { return }
        do {
            let draws = bandDraws
            framebuffer.withBands(draws.bands) { index, band in draws.draw(band: index, into: band) }
        }
        bandDraws.removeAll()
    }

    /// R_DrawViewModel: the weapon, lit at least a little, always through the clipping path.
    func drawViewModel(_ weapon: EntityPose, fieldOfView: Float) {
        guard settings.drawsViewModel, fieldOfView <= 90 else { return }
        guard models.indices.contains(weapon.model), case .alias(let alias) = models[weapon.model] else { return }
        let lighting = Self.modelLighting(
            lightLevel: lightLevel(at: weapon.origin), origin: weapon.origin, lights: lights, time: time,
            isViewModel: true)
        drawAliasModel(alias, pose: weapon, lighting: lighting, acceptance: [], isViewModel: true)
        drawRecordedRows()
    }

    /// The lighting R_DrawEntitiesOnList and R_DrawViewModel give a model: the light below it, at least 24 for
    /// the weapon, plus every live dynamic light within reach, capped so models do not overbrighten.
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

    // Lighting is capped so models do not overbrighten.
    private static func clampedModelLight(_ lighting: AliasLighting) -> AliasLighting {
        var result = lighting
        if result.ambient > 128 { result.ambient = 128 }
        if result.ambient + result.shade > 192 { result.shade = 192 - result.ambient }
        return result
    }

    /// The colormap an entity's skin is shaded through: the standard one, or a player's colour translation.
    func colormap(forEntity entity: EntityPose, isViewModel: Bool) -> [UInt8] {
        guard !isViewModel, entity.colormap > 0, entity.colormap <= scores.count else { return colormap }
        let colors = scores[entity.colormap - 1].colors
        if let cached = translations[colors] { return cached }
        let translated = Self.translation(of: colormap, colors: colors)
        translations[colors] = translated
        return translated
    }

    /// CL_NewTranslation: the shirt and pants ranges of every light row replaced by the player's colours.
    /// Ranges above 128 run backwards in the palette, so they are copied reversed.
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
