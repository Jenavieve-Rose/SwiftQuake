// SPDX-License-Identifier: GPL-2.0-or-later
// Not in WinQuake, which draws each host frame once. Later engines draw between host frames the same way: the
// game keeps its own pace and only the picture moves more often.
import QuakeAssets

extension RenderFrame {
    /// The furthest anything may move in one host frame and still be drawn on its way, as in `CL_RelinkEntities`;
    /// further is a teleport.
    private static let longestStep: Float = 100

    /// The most the view may turn in one host frame, apart from the mouse, and still be drawn on its way.
    ///
    /// A teleporter, a death or a new level turns it at once.
    private static let widestTurn: Float = 45

    /// Returns the picture part of the way from `previous` to this frame, with the view turned by `turn`.
    ///
    /// The host draws more often than the game runs, so it keeps the last two frames and draws between them.
    /// A `fraction` of 1 puts everything where this frame has it, and 0 where `previous` had it. The
    /// entities, view, weapon, dynamic lights, particles and ``HUDState/time`` move; the frame's other values
    /// are this frame's own.
    ///
    /// What the mouse turned within this frame is shown whole, so aiming never waits. Levels, teleports and
    /// entities that are new or have changed model are shown where this frame has them. If the camera ends
    /// up in a different leaf, the frame gets that leaf and its potentially visible set.
    ///
    /// ```swift
    /// let picture = latest.drawn(since: previous, fraction: 0.5, turn: pendingTurn)
    /// ```
    ///
    /// - Parameters:
    ///   - previous: The frame before this one, or `nil` if there is none. A frame of a different level is
    ///     ignored.
    ///   - fraction: How far from `previous` to this frame to draw, clamped to 0...1.
    ///   - turn: The pitch in `x` and yaw in `y`, in degrees, that the mouse has turned the view by since
    ///     this frame was made.
    /// - Returns: A copy of this frame with the moving parts placed between the two frames.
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

    /// Moves the view, entities, lights, particles and time `back` of the way to where `previous` had them.
    ///
    /// - Parameters:
    ///   - back: The share of the way back to `previous`, from 0 to 1.
    ///   - previous: The frame before this one, of the same level.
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

    /// Moves the camera and the view weapon `back` of the way to where `previous` had them.
    ///
    /// Nothing moves when one frame is an intermission and the other isn't, or when the eye moved too far to
    /// be movement. A weapon that changed model follows the eye instead of its own path. The mouse's own turn
    /// in ``mouseTurn`` is left out of the angles that are blended.
    ///
    /// - Parameters:
    ///   - back: The share of the way back to `previous`, from 0 to 1.
    ///   - previous: The frame before this one.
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

    /// Moves the entities in `poses` `back` of the way to where `previous` had them.
    ///
    /// Both lists are in order of entity number, so one walk pairs them up. An entity that is new, has a
    /// different model or moved too far stays where it is. A beam segment's angles aren't blended, because
    /// each segment rolls at random every frame.
    ///
    /// - Parameters:
    ///   - poses: This frame's poses, changed in place.
    ///   - back: The share of the way back to `previous`, from 0 to 1.
    ///   - previous: The same list from the frame before.
    ///   - beamSegmentBase: The first entity number of a beam segment at this level's limits. A pose with this
    ///     number or a higher one is a segment.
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

    /// Returns the way from `start` to `end`, or `nil` when it is too far to be movement.
    ///
    /// - Parameters:
    ///   - start: The position in the earlier frame.
    ///   - end: The position in this frame.
    /// - Returns: `end - start`, or `nil` if any component is more than 100 units, which is a teleport.
    private static func step(from start: SIMD3<Float>, to end: SIMD3<Float>) -> SIMD3<Float>? {
        let step = end - start
        return step.min() < -longestStep || step.max() > longestStep ? nil : step
    }

    /// Returns the turn from `start` to `end` by the shorter way round, in degrees.
    ///
    /// - Parameters:
    ///   - start: The angles in the earlier frame.
    ///   - end: The angles in this frame.
    /// - Returns: The change in each angle, taking the shorter way past 0 and 360.
    private static func shortTurn(from start: SIMD3<Float>, to end: SIMD3<Float>) -> SIMD3<Float> {
        AngleMath.interpolate(from: start, to: end, fraction: 1) - start
    }

    /// Returns the turn from `start` to `end`, or no turn when it is too wide to be shown on its way.
    ///
    /// - Parameters:
    ///   - start: The angles in the earlier frame, with the mouse's turn added.
    ///   - end: The angles in this frame.
    /// - Returns: The change in each angle, with whole turns removed; zero if any is more than 45 degrees.
    private static func turn(from start: SIMD3<Float>, to end: SIMD3<Float>) -> SIMD3<Float> {
        // Mouse yaw is not wrapped until the next move, so whole turns may separate the two.
        var turn = end - start
        for axis in 0..<3 { turn[axis] -= 360 * (turn[axis] / 360).rounded() }
        return turn.min() < -widestTurn || turn.max() > widestTurn ? .zero : turn
    }
}
