// SPDX-License-Identifier: GPL-2.0-or-later
// The render-time half of a frame follows id Software's WinQuake r_main.c (R_SetupFrame), r_part.c
// (R_DrawParticles), r_light.c (R_AnimateLight), view.c (V_UpdatePalette, R_DrawViewModel's checks)
// and host.c (CL_DecayLights after the screen update).
import QuakeAssets
import QuakeFoundation

extension GameClient {
    /// Advances the effects and the palette for this frame and returns the finished snapshot.
    ///
    /// This is the render-time half of ``makeFrame(delta:pitchDrift:)``, which has already placed the entities
    /// and the camera. It does what WinQuake does while it draws:
    ///
    /// - It finds the leaf the camera is in and that leaf's potentially visible set (`R_SetupFrame`).
    /// - It takes the particles to draw, then moves them (`R_DrawParticles`).
    /// - It takes the dynamic lights that shine, then, once the client is signed on, shrinks them
    ///   (`CL_DecayLights`).
    /// - It works out each light style's brightness (`R_AnimateLight`) and the tinted palette
    ///   (`V_UpdatePalette`).
    /// - It decides whether the view weapon is drawn: the player holds one, is alive and isn't invisible
    ///   (`R_DrawViewModel`).
    ///
    /// Under the extended profile, once the client is signed on, it first draws the random numbers that
    /// vkQuake's scripted particles draw every rendered frame (ledger L16; see ``ScriptedParticleClock``).
    /// vkQuake renders the view, and so updates those particles, only once signed on (`V_RenderView`).
    ///
    /// The snapshot carries the mouse turn gathered since the last frame, and the client's count of it starts
    /// again from zero.
    ///
    /// - Parameters:
    ///   - world: The level being played.
    ///   - visible: The moving entities and beam segments to draw, which become
    ///     ``RenderFrame/visibleEntities``.
    ///   - fraction: How far between the last two server messages the entities were placed, from 0 to 1.
    ///   - delta: The length of the host frame in seconds, which fades the damage and bonus flashes.
    /// - Returns: The frame's snapshot.
    /// - Throws: `MalformedDataError` when the map can't give the potentially visible set of the camera's
    ///   leaf.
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

    /// Returns the brightness of each light style at the client's current time.
    ///
    /// A style's pattern is a string of letters, and the style steps through it at ten letters a second,
    /// starting again when it reaches the end (`R_AnimateLight`). A letter is worth 22 for each place it is
    /// after `a`: `a` is 0 and dark, `m` is 264 and about normal, and `z` is 550 and about double. A style
    /// with no pattern is 256, which is normal.
    ///
    /// - Returns: One value for each of the 64 light styles, in style order.
    private func lightStyleValues() -> [Int] {
        let step = Int(state.time * 10)
        return state.lightStyles.map { pattern in
            let letters = Array(pattern.unicodeScalars)
            guard !letters.isEmpty else { return 256 }
            return (Int(letters[step % letters.count].value) - Int(UnicodeScalar("a").value)) * 22
        }
    }

    /// Returns what the status bar, scoreboard, console and centred text show now.
    ///
    /// Every ``RenderFrame`` carries this state in ``RenderFrame/hud``. A host also calls this method
    /// itself when there is no level to draw, so that the console and the menus can be drawn at start-up.
    /// ``HUDState/screen`` and ``HUDState/teamPlay`` are left at their defaults for the host to fill in.
    ///
    /// ```swift
    /// var hud = game.client.hudState()
    /// hud.screen = screenInput(consoleHeight: hud.consoleHeight)
    /// ```
    ///
    /// - Returns: The 2D layer's state, with an empty level name when no level is loaded.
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
