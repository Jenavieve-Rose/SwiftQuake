// SPDX-License-Identifier: GPL-2.0-or-later
// Frame assembly follows id Software's WinQuake cl_main.c (CL_LerpPoint, CL_RelinkEntities), cl_tent.c
// (CL_UpdateTEnts), view.c (V_RenderView), r_light.c (R_AnimateLight) and screen.c (SCR_SetUpToDrawConsole).
import QuakeAssets
import QuakeFoundation

extension GameClient {

    /// The most moving entities and beam segments this level draws in one frame (`MAX_VISEDICTS`).
    ///
    /// WinQuake drops entities past 256. vkQuake's list grows, so under the extended profile this is
    /// `Int.max`, which means no limit. Without a ``levelProfile`` the cap is WinQuake's.
    var visibleEntityCapacity: Int {
        let limit = (levelProfile ?? .classic).limits.visibleEntities
        return limit.overflow == .grows ? .max : limit.capacity
    }

    /// Finishes the host frame: places entities, effects and the camera, and returns the snapshot.
    ///
    /// Returns `nil` before the server has described a level.
    ///
    /// ```swift
    /// if let frame = try client.makeFrame(delta: hostFrameTime) {
    ///     renderer.draw(frame)
    /// }
    /// ```
    ///
    /// - Parameters:
    ///   - delta: The host frame's duration, in seconds.
    ///   - pitchDrift: The settings `V_DriftPitch` reads, for a client that recentres the view pitch itself;
    ///     it drifts after the entities are placed, as `V_CalcRefdef` does. `nil` leaves the pitch alone.
    /// - Returns: The frame to draw and hear, or `nil` before a level has started.
    /// - Throws: Any error from assembling the frame, such as a model the level doesn't have.
    public mutating func makeFrame(delta: Double, pitchDrift: MoveSettings? = nil) throws -> RenderFrame? {
        guard let world = state.world else { return nil }
        let fraction = interpolationFraction()
        if usesRecordedAngles {
            state.viewAngles = AngleMath.interpolate(
                from: state.previousRecordedAngles, to: state.latestRecordedAngles, fraction: fraction)
        }
        state.velocity = state.previousVelocity + fraction * (state.latestVelocity - state.previousVelocity)
        var visible = relinkEntities(fraction: fraction, world: world)
        var player =
            state.entities.indices.contains(state.viewEntity)
            ? state.entities[state.viewEntity].pose : EntityPose(id: state.viewEntity)
        visible += effects.beamSegments(
            time: state.time, viewer: player, room: visibleEntityCapacity - visible.count,
            modelIndex: { world.modelIndex(of: $0.modelPath) ?? 0 }, random: &random)
        if let pitchDrift, showsPlayerView { driftPitch(settings: pitchDrift, frameTime: delta) }
        view.update(viewInput(delta: delta), player: &player)
        if state.entities.indices.contains(player.id) { state.entities[player.id].pose = player }
        slideConsole(delta: delta)
        return try finishFrame(world: world, visible: visible, fraction: fraction, delta: delta)
    }

    /// Returns where between the last two server messages the client is (`CL_LerpPoint`).
    ///
    /// It may adjust client time: when the fraction falls more than 1% outside 0...1, the client's time snaps
    /// back to the previous or latest server time. A gap of more than a tenth of a second between messages
    /// (a dropped packet or the start of a demo) is treated as a tenth of a second. With no server motion to
    /// interpolate, client time is the server time and the fraction is 1.
    ///
    /// - Returns: A fraction from 0 (the previous message) to 1 (the latest).
    private mutating func interpolationFraction() -> Float {
        var span = Float(state.serverTime - state.previousServerTime)
        if span == 0 || !interpolatesMotion {
            state.time = state.serverTime
            return 1
        }
        if Double(span) > 0.1 {  // A dropped packet or the start of a demo.
            state.previousServerTime = state.serverTime - 0.1
            span = 0.1
        }
        let fraction = Float((state.time - state.previousServerTime) / Double(span))
        if fraction < 0 {
            if fraction < -0.01 { state.time = state.previousServerTime }
            return 0
        }
        if fraction > 1 {
            if fraction > 1.01 { state.time = state.serverTime }
            return 1
        }
        return fraction
    }

    /// Moves every server entity to its interpolated place and starts its effects (`CL_RelinkEntities`).
    ///
    /// An entity missing from the latest message loses its model. The player's own entity isn't included in
    /// the result, and the list stops at ``visibleEntityCapacity``: 256, or no limit under the extended profile.
    ///
    /// - Parameters:
    ///   - fraction: How far between the previous and latest server messages the client is, from 0 to 1.
    ///   - world: The level, which says which models rotate or leave trails.
    /// - Returns: The poses of the entities to draw this frame.
    private mutating func relinkEntities(fraction: Float, world: ClientWorld) -> [EntityPose] {
        let spin = AngleMath.reduced(Float(100 * state.time))
        var visible: [EntityPose] = []
        for number in state.entities.indices.dropFirst() {
            var entity = state.entities[number]
            guard entity.pose.model != 0 else { continue }
            guard entity.messageTime == state.serverTime else {
                state.entities[number].pose.model = 0  // Not in the latest message: it has gone.
                continue
            }
            let previousOrigin = entity.pose.origin
            if entity.forcesLink {
                entity.pose.origin = entity.latestOrigin
                entity.pose.angles = entity.latestAngles
            } else {
                let delta = entity.latestOrigin - entity.previousOrigin
                let teleported = delta.min() < -100 || delta.max() > 100
                let step = teleported ? 1 : fraction
                entity.pose.origin = entity.previousOrigin + step * delta
                entity.pose.angles = AngleMath.interpolate(
                    from: entity.previousAngles, to: entity.latestAngles, fraction: step)
            }
            let model = world.models[entity.pose.model]
            let trailEffects = model?.trailEffects ?? []
            if trailEffects.contains(.rotates) { entity.pose.angles.y = spin }
            effects.emit(
                for: entity.pose, from: previousOrigin, trail: EffectsSystem.Trail(trailEffects), time: state.time,
                random: &random)
            entity.forcesLink = false
            state.entities[number] = entity
            if number != state.viewEntity && visible.count < visibleEntityCapacity {
                visible.append(entity.pose)
            }
        }
        return visible
    }

    /// Returns the client's state in the form the view calculator reads.
    ///
    /// - Parameter delta: The host frame's duration, in seconds.
    /// - Returns: The input for ``ViewCalculator``.
    private func viewInput(delta: Double) -> ViewCalculator.Input {
        ViewCalculator.Input(
            time: state.time, oldTime: state.oldTime, delta: delta, viewAngles: state.viewAngles,
            velocity: state.velocity, punchAngles: state.punchAngles, viewHeight: state.viewHeight,
            isOnGround: state.isOnGround, isPaused: state.isPaused, intermission: state.intermission,
            stats: state.stats)
    }

    /// Slides the console to where it should be (`SCR_SetUpToDrawConsole`).
    ///
    /// The console covers the screen until sign-on, then reaches half way down while it has the keyboard. It
    /// slides at `scr_conspeed`, 300 lines a second.
    ///
    /// - Parameter delta: The host frame's duration, in seconds.
    private mutating func slideConsole(delta: Double) {
        guard isSignedOn else {
            consoleHeight = 200
            return
        }
        let target: Float = isConsoleOpen ? 100 : 0
        if target < consoleHeight {
            consoleHeight = max(target, Float(Double(consoleHeight) - 300 * delta))
        } else if target > consoleHeight {
            consoleHeight = min(target, Float(Double(consoleHeight) + 300 * delta))
        }
    }
}
