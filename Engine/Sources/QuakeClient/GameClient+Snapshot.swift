// SPDX-License-Identifier: GPL-2.0-or-later
// The render-time half of a frame follows id Software's WinQuake r_main.c (R_SetupFrame), r_part.c
// (R_DrawParticles), r_light.c (R_AnimateLight), view.c (V_UpdatePalette, R_DrawViewModel's checks)
// and host.c (CL_DecayLights after the screen update).
import QuakeAssets
import QuakeFoundation

extension GameClient {
    mutating func finishFrame(world: ClientWorld, visible: [EntityPose], fraction: Float, delta: Double) throws
        -> RenderFrame
    {
        let camera = view.camera
        let viewLeaf = world.map.leafIndex(containing: camera.origin)
        let frameTime = Float(state.time - state.oldTime)
        // vkQuake renders the view, and so updates its scripted particles, only once signed on (V_RenderView).
        if isSignedOn, levelProfile?.follows(.scriptedParticles) == true {
            scriptedParticleClock.advance(time: state.time, random: &random)
        }
        let particles = effects.advanceParticles(time: state.time, frameTime: frameTime)
        let lights = effects.shiningLights(time: state.time)
        let palette = view.palette.update(
            shifts: &state.colorShifts, contents: world.map.leaves[viewLeaf].contents, items: state.items,
            delta: delta, base: assets.palette)
        if isSignedOn { effects.decayLights(time: state.time, frameTime: frameTime) }
        let weapon = view.weapon
        defer { mouseTurn = .zero }
        return RenderFrame(
            number: frameNumber, world: world, camera: camera, mouseTurn: mouseTurn, viewLeaf: viewLeaf,
            potentiallyVisibleSet: try world.map.potentiallyVisibleSet(fromLeaf: viewLeaf),
            entities: state.entities.map(\.pose).filter { $0.model != 0 }, beamSegmentBase: effects.beamSegmentBase,
            visibleEntities: visible,
            staticEntities: state.staticEntities, viewWeapon: weapon,
            drawsViewWeapon: weapon != nil && state.stats[.health] > 0 && !state.items.contains(.invisibility),
            lights: lights, particles: particles.map(\.particle),
            particleSteps: particles.map(\.step), lightStyleValues: lightStyleValues(), palette: palette,
            interpolationFraction: fraction, hud: hudState(), sounds: state.sounds, staticSounds: state.staticSounds,
            cdTrack: state.cdTrack, loopTrack: state.loopTrack)
    }

    /// Each style's brightness this frame: its pattern stepped at 10 letters a second, 'a' dark, 'm' normal, 'z'
    /// double (`R_AnimateLight`). An unset style is normal.
    private func lightStyleValues() -> [Int] {
        let step = Int(state.time * 10)
        return state.lightStyles.map { pattern in
            let letters = Array(pattern.unicodeScalars)
            guard !letters.isEmpty else { return 256 }
            return (Int(letters[step % letters.count].value) - Int(UnicodeScalar("a").value)) * 22
        }
    }

    /// The 2D layer's state, also when there is no level to draw (the console and menus at start-up).
    public func hudState() -> HUDState {
        var hud = HUDState(
            time: state.time, stats: state.stats, items: state.items, itemPickupTimes: state.itemPickupTimes,
            faceFlinchTime: state.faceFlinchTime, scores: state.scores, gameType: state.gameType,
            levelName: state.world?.levelName ?? "", intermission: state.intermission,
            completedTime: state.completedTime, centerText: state.centerText,
            centerPrintTime: state.centerPrintTime, isPaused: state.isPaused, showsSellScreen: state.showsSellScreen,
            consoleHeight: consoleHeight, printedText: state.printedText,
            printedCount: state.printedCount, viewEntity: state.viewEntity)
        hud.missionPack = assets.files.missionPack
        return hud
    }
}
