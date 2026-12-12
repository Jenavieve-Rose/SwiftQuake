// SPDX-License-Identifier: GPL-2.0-or-later
// Not in WinQuake, which draws each host frame once. Later engines draw between host frames the same way: the
// game keeps its own pace and only the picture moves more often.
import QuakeAssets

extension RenderFrame {
    /// The furthest anything may move in one host frame and still be drawn on its way, as in `CL_RelinkEntities`;
    /// further is a teleport.
    private static let longestStep: Float = 100
    /// The most the view may turn in one host frame, apart from the mouse, and still be drawn on its way. A
    /// teleporter, a death or a new level turns it at once.
    private static let widestTurn: Float = 45

    /// The picture part of the way from `previous` to this frame, `fraction` in 0...1, with the view turned by
    /// `turn` (pitch and yaw the mouse has moved since this frame).
    ///
    /// What the mouse turned within this frame is shown whole, so aiming never waits. Levels, teleports and
    /// entities that are new or have changed model are shown where this frame has them.
    public func drawn(since previous: RenderFrame?, fraction: Float, turn: SIMD2<Float>) -> RenderFrame {
        var frame = self
        let back = 1 - min(max(fraction, 0), 1)
        if back > 0, let previous, previous.world.identity == world.identity { frame.step(back: back, to: previous) }
        if turn != .zero {
            frame.camera.angles += SIMD3(turn, 0)
            frame.viewWeapon?.angles += SIMD3(-turn.x, turn.y, 0)
        }
        if frame.camera.origin != camera.origin {
            let leaf = world.map.leafIndex(containing: frame.camera.origin)
            if leaf != viewLeaf, let visible = try? world.map.potentiallyVisibleSet(fromLeaf: leaf) {
                frame.viewLeaf = leaf
                frame.potentiallyVisibleSet = visible
            }
        }
        return frame
    }

    /// Moves everything `back` of the way to where `previous` had it.
    private mutating func step(back: Float, to previous: RenderFrame) {
        stepView(back: back, to: previous)
        Self.step(&entities, back: back, to: previous.entities, beamSegmentBase: beamSegmentBase)
        Self.step(&visibleEntities, back: back, to: previous.visibleEntities, beamSegmentBase: beamSegmentBase)
        for index in lights.indices where lights[index].key != 0 {
            guard let old = previous.lights.first(where: { $0.key == lights[index].key }),
                let step = Self.step(from: old.origin, to: lights[index].origin)
            else { continue }
            lights[index].origin -= back * step
        }
        if particleSteps.count == particles.count {
            for index in particles.indices { particles[index].origin -= back * particleSteps[index] }
        }
        let time = hud.time - previous.hud.time
        if time > 0, time < 0.2 { hud.time -= Double(back) * time }
    }

    private mutating func stepView(back: Float, to previous: RenderFrame) {
        guard (hud.intermission == nil) == (previous.hud.intermission == nil),
            let step = Self.step(from: previous.camera.origin, to: camera.origin)
        else { return }
        camera.origin -= back * step
        let mouse = SIMD3(mouseTurn, 0)
        camera.angles -= back * Self.turn(from: previous.camera.angles + mouse, to: camera.angles)
        guard var weapon = viewWeapon else { return }
        guard let old = previous.viewWeapon, old.model == weapon.model,
            let weaponStep = Self.step(from: old.origin, to: weapon.origin)
        else {
            weapon.origin -= back * step  // A new weapon still moves with the eye.
            viewWeapon = weapon
            return
        }
        weapon.origin -= back * weaponStep
        weapon.angles -= back * Self.turn(from: old.angles + SIMD3(-mouse.x, mouse.y, 0), to: weapon.angles)
        viewWeapon = weapon
    }

    // Both lists are in order of entity number, so one walk pairs them up.
    private static func step(_ poses: inout [EntityPose], back: Float, to previous: [EntityPose], beamSegmentBase: Int)
    {
        var old = previous.startIndex
        for index in poses.indices {
            while old < previous.endIndex, previous[old].id < poses[index].id { old += 1 }
            guard old < previous.endIndex else { return }
            guard previous[old].id == poses[index].id, previous[old].model == poses[index].model,
                let step = step(from: previous[old].origin, to: poses[index].origin)
            else { continue }
            poses[index].origin -= back * step
            // Each segment of a beam rolls at random every frame.
            guard poses[index].id < beamSegmentBase else { continue }
            poses[index].angles =
                poses[index].angles - back * shortTurn(from: previous[old].angles, to: poses[index].angles)
        }
    }

    /// The way from `start` to `end`, or nil when it is too far to be movement.
    private static func step(from start: SIMD3<Float>, to end: SIMD3<Float>) -> SIMD3<Float>? {
        let step = end - start
        return step.min() < -longestStep || step.max() > longestStep ? nil : step
    }

    private static func shortTurn(from start: SIMD3<Float>, to end: SIMD3<Float>) -> SIMD3<Float> {
        AngleMath.interpolate(from: start, to: end, fraction: 1) - start
    }

    /// The turn from `start` to `end`, or none when it is too wide to be shown on its way.
    private static func turn(from start: SIMD3<Float>, to end: SIMD3<Float>) -> SIMD3<Float> {
        // Mouse yaw is not wrapped until the next move, so whole turns may separate the two.
        var turn = end - start
        for axis in 0..<3 { turn[axis] -= 360 * (turn[axis] / 360).rounded() }
        return turn.min() < -widestTurn || turn.max() > widestTurn ? .zero : turn
    }
}
